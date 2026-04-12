#Requires -Version 5.1
<#
.SYNOPSIS
    Flutter Development Environment Setup Script

.DESCRIPTION
    Installs Flutter, Android Studio, Android SDK, and Gradle from local archives.
    Supports parallel/sequential extraction via WinRAR (with 7-Zip fallback).
    Automatically self-elevates to Administrator when required.
    Compatible with Windows PowerShell 5.1+

.PARAMETER Mode
    Official : Flutter only; SDK managed by Android Studio SDK Manager.
    Offline  : Full offline installation including SDK and Gradle cache. (default)

.PARAMETER ExtractionMode
    Parallel   : Extract eligible archives simultaneously. (default)
    Sequential : Extract one archive at a time.

.PARAMETER MaxParallelExtractions
    Maximum concurrent WinRAR processes when ExtractionMode is Parallel. (1-4, default 3)

.PARAMETER ArchiveStrategy
    Alphabetical : Pick the first archive alphabetically. (default)
    Latest       : Pick the most recently modified archive.

.PARAMETER PathScope
    User    : Update PATH for the current user only. (default)
    Machine : Update PATH system-wide (requires elevation).

.PARAMETER FlutterRoot
    Parent folder where the flutter directory will be extracted.
    Default: %USERPROFILE%\develop

.PARAMETER AndroidSdkRoot
    Target path for Android SDK extraction.
    Default: %LOCALAPPDATA%\Android\Sdk

.PARAMETER ScriptBasePath
    Internal - passed automatically by the self-elevation re-launch.
    Do not set this manually.

.PARAMETER NonInteractive
    Suppress all confirmation prompts (for CI/automated use).

.PARAMETER KeepLog
    Retain the log file even when the script completes without errors.

.EXAMPLE
    .\setup.ps1
    .\setup.ps1 -Mode Official -PathScope Machine
    .\setup.ps1 -ExtractionMode Sequential -ArchiveStrategy Latest -KeepLog
#>
[CmdletBinding()]
param(
    [ValidateSet("Official", "Offline")]
    [string]$Mode = "Offline",

    [ValidateSet("Parallel", "Sequential")]
    [string]$ExtractionMode = "Parallel",

    [ValidateRange(1, 4)]
    [int]$MaxParallelExtractions = 3,

    [ValidateSet("Latest", "Alphabetical")]
    [string]$ArchiveStrategy = "Alphabetical",

    [ValidateSet("User", "Machine")]
    [string]$PathScope = "User",

    [string]$FlutterRoot = (Join-Path $env:USERPROFILE "develop"),
    [string]$AndroidSdkRoot = (Join-Path $env:LOCALAPPDATA "Android\Sdk"),

    [string]$ScriptBasePath = "",

    [switch]$NonInteractive,
    [switch]$KeepLog
)

# ----------------------------------------------------------------
# SELF-ELEVATION
# ----------------------------------------------------------------
$currentIdentity  = [Security.Principal.WindowsIdentity]::GetCurrent()
$currentPrincipal = [Security.Principal.WindowsPrincipal]$currentIdentity
$isAdmin          = $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin) {
    $realBase   = $PSScriptRoot
    $scriptFile = $MyInvocation.MyCommand.Path

    $forwardArgs = New-Object System.Collections.Generic.List[string]
    $forwardArgs.Add("-NoProfile")
    $forwardArgs.Add("-ExecutionPolicy")
    $forwardArgs.Add("Bypass")
    $forwardArgs.Add("-File")
    $forwardArgs.Add("`"$scriptFile`"")

    foreach ($kv in $PSBoundParameters.GetEnumerator()) {
        if ($kv.Key -eq "ScriptBasePath") { continue }
        $val = $kv.Value
        if ($val -is [switch]) {
            if ($val.IsPresent) { $forwardArgs.Add("-$($kv.Key)") }
        } else {
            $forwardArgs.Add("-$($kv.Key)")
            $forwardArgs.Add("`"$val`"")
        }
    }

    $forwardArgs.Add("-ScriptBasePath")
    $forwardArgs.Add("`"$realBase`"")

    Start-Process -FilePath "powershell.exe" `
                  -ArgumentList $forwardArgs `
                  -Verb RunAs
    exit
}

# ----------------------------------------------------------------
# RESOLVE SCRIPT BASE PATH
# After UAC elevation the CWD may become System32.
# ----------------------------------------------------------------
if ($ScriptBasePath -ne "" -and (Test-Path $ScriptBasePath)) {
    $scriptPath = $ScriptBasePath
} else {
    $scriptPath = $PSScriptRoot
}

# ----------------------------------------------------------------
# LOGGING
# ----------------------------------------------------------------
$logFile         = Join-Path $scriptPath "setup_log.txt"
$global:HasError = $false

function Write-Log {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [string]$Color = "White",
        [switch]$IsError
    )
    $entry = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') - $Message"
    Write-Host $Message -ForegroundColor $Color
    Add-Content -Path $logFile -Value $entry -Encoding UTF8
    if ($IsError) { $global:HasError = $true }
}

# ----------------------------------------------------------------
# ARCHIVE EXTENSION HELPER
# ----------------------------------------------------------------
function Get-ArchiveExtension {
    param([Parameter(Mandatory = $true)][string]$ArchivePath)
    if ($ArchivePath.ToLowerInvariant().EndsWith(".tar.gz")) { return ".tar.gz" }
    return [System.IO.Path]::GetExtension($ArchivePath).ToLowerInvariant()
}

# ----------------------------------------------------------------
# TOOL DISCOVERY
# ----------------------------------------------------------------
function Find-ToolInPaths {
    param(
        [Parameter(Mandatory = $true)][string]$CommandName,
        [string[]]$FallbackPaths = @()
    )
    $cmd = Get-Command $CommandName -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in $FallbackPaths) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

function Get-WinRARPath {
    $gui = Find-ToolInPaths "WinRAR.exe" @(
        "$env:ProgramFiles\WinRAR\WinRAR.exe",
        "${env:ProgramFiles(x86)}\WinRAR\WinRAR.exe"
    )
    if ($gui) { return $gui }
    return Find-ToolInPaths "rar.exe" @(
        "$env:ProgramFiles\WinRAR\rar.exe",
        "${env:ProgramFiles(x86)}\WinRAR\rar.exe"
    )
}

function Get-SevenZipPath {
    return Find-ToolInPaths "7z.exe" @(
        "$env:ProgramFiles\7-Zip\7z.exe",
        "${env:ProgramFiles(x86)}\7-Zip\7z.exe"
    )
}

# ----------------------------------------------------------------
# WINRAR INSTALLER DISCOVERY AND INSTALLATION
# ----------------------------------------------------------------
function Get-WinRARInstaller {
    param([Parameter(Mandatory = $true)][string]$BasePath)
    $candidates = @()
    foreach ($pattern in @("winrar*.exe", "wrar*.exe")) {
        $found = Get-ChildItem -Path $BasePath -File -Filter $pattern -ErrorAction SilentlyContinue
        if ($found) { $candidates += $found }
    }
    if ($candidates.Count -eq 0) { return $null }
    return ($candidates | Sort-Object Name | Select-Object -First 1).FullName
}

function Install-WinRAR {
    param([Parameter(Mandatory = $true)][string]$InstallerPath)
    Write-Log "WinRAR not found - installing silently from: $InstallerPath" "Cyan"
    $p = Start-Process -FilePath $InstallerPath -ArgumentList "/S" -Wait -PassThru -NoNewWindow
    if ($p.ExitCode -ne 0) {
        Write-Log "`u{26A0} WinRAR installer returned exit code $($p.ExitCode) - verifying anyway..." "Yellow"
    }
}

# ----------------------------------------------------------------
# EXTRACTOR RESOLUTION
# Priority: WinRAR (PATH or local installer) -> 7-Zip -> error
# ----------------------------------------------------------------
function Resolve-Extractor {
    param([Parameter(Mandatory = $true)][string]$BasePath)

    $winrar = Get-WinRARPath
    if ($winrar) {
        Write-Log "`u{2714} WinRAR found: $winrar" "Green"
        return [PSCustomObject]@{ Path = $winrar; Type = "WinRAR" }
    }

    $installer = Get-WinRARInstaller -BasePath $BasePath
    if ($installer) {
        Install-WinRAR -InstallerPath $installer
        $winrar = Get-WinRARPath
        if ($winrar) {
            Write-Log "`u{2714} WinRAR installed successfully: $winrar" "Green"
            return [PSCustomObject]@{ Path = $winrar; Type = "WinRAR" }
        }
        Write-Log "`u{26A0} WinRAR installation could not be verified." "Yellow"
    }

    $sevenZip = Get-SevenZipPath
    if ($sevenZip) {
        Write-Log "`u{26A0} WinRAR unavailable - falling back to 7-Zip: $sevenZip" "Yellow"
        return [PSCustomObject]@{ Path = $sevenZip; Type = "SevenZip" }
    }

    Write-Log "`u{274C} No extraction tool found." "Red" -IsError
    Write-Log "`u{274C} Place a WinRAR installer (winrar*.exe or wrar*.exe) next to setup.ps1 and re-run." "Red" -IsError
    throw "No extraction tool available."
}

# ----------------------------------------------------------------
# EXTRACTION TOOL INFO PER ARCHIVE
# ----------------------------------------------------------------
function Get-ExtractionToolInfo {
    param(
        [Parameter(Mandatory = $true)][string]$ArchivePath,
        [Parameter(Mandatory = $true)][PSCustomObject]$Extractor
    )
    $ext       = Get-ArchiveExtension -ArchivePath $ArchivePath
    $supported = @(".zip", ".rar", ".7z", ".tar.gz")

    if ($supported -notcontains $ext) {
        return [PSCustomObject]@{ Extension = $ext; Tool = $null; Type = $null; ExtractorType = $null }
    }

    if ($Extractor.Type -eq "SevenZip" -and $ext -eq ".tar.gz") {
        $type = "SevenZipTarGz"
    } elseif ($Extractor.Type -eq "SevenZip") {
        $type = "SevenZip"
    } elseif ($ext -eq ".tar.gz") {
        $type = "WinRARTarGz"
    } else {
        $type = "WinRAR"
    }

    return [PSCustomObject]@{
        Extension     = $ext
        Tool          = $Extractor.Path
        Type          = $type
        ExtractorType = $Extractor.Type
    }
}

# ----------------------------------------------------------------
# ARCHIVE CANDIDATE DISCOVERY
# ----------------------------------------------------------------
function Get-ArchiveCandidates {
    param(
        [Parameter(Mandatory = $true)][string]$BasePath,
        [Parameter(Mandatory = $true)][string[]]$Patterns,
        [string]$Strategy = "Alphabetical"
    )
    $candidates = @()
    foreach ($pattern in $Patterns) {
        $found = Get-ChildItem -Path $BasePath -File -Filter $pattern -ErrorAction SilentlyContinue
        if ($found) { $candidates += $found }
    }
    if ($candidates.Count -eq 0) { return @() }

    $unique = $candidates | Sort-Object FullName -Unique
    if ($Strategy -eq "Latest") {
        return @($unique | Sort-Object LastWriteTime -Descending)
    }
    return @($unique | Sort-Object Name)
}

# ----------------------------------------------------------------
# PATH MANAGEMENT
# ----------------------------------------------------------------
function Get-NormalisedPathKey {
    param([Parameter(Mandatory = $true)][string]$PathValue)
    return $PathValue.Trim().TrimEnd('\').ToLowerInvariant()
}

function Add-PathEntries {
    param(
        [Parameter(Mandatory = $true)][string[]]$Entries,
        [string]$Scope = "User"
    )
    $rawPath = [Environment]::GetEnvironmentVariable("Path", $Scope)
    if (-not $rawPath) { $rawPath = "" }

    $current = $rawPath -split ';' | Where-Object { $_ -ne "" }

    $ordered = New-Object System.Collections.Generic.List[string]
    $seen    = New-Object System.Collections.Generic.HashSet[string]

    foreach ($e in $current) {
        $key = Get-NormalisedPathKey $e
        if ($seen.Add($key)) {
            $ordered.Add($e.Trim().TrimEnd('\'))
        }
    }

    $added = New-Object System.Collections.Generic.List[string]
    foreach ($e in $Entries) {
        if ([string]::IsNullOrWhiteSpace($e)) { continue }
        $trimmed = $e.Trim().TrimEnd('\')
        if (-not (Test-Path $trimmed)) { continue }
        $key = Get-NormalisedPathKey $trimmed
        if ($seen.Add($key)) {
            $ordered.Add($trimmed)
            $added.Add($trimmed)
        }
    }

    [Environment]::SetEnvironmentVariable("Path", ($ordered -join ';'), $Scope)
    return $added.ToArray()
}

function Remove-FlutterFromPath {
    param([string]$Scope = "User")
    $rawPath = [Environment]::GetEnvironmentVariable("Path", $Scope)
    if (-not $rawPath) { return }
    $kept = ($rawPath -split ';') | Where-Object {
        $_ -ne "" -and $_.ToLowerInvariant() -notlike "*\flutter\bin*"
    }
    [Environment]::SetEnvironmentVariable("Path", ($kept -join ';'), $Scope)
}

# ----------------------------------------------------------------
# DISK SPACE CHECK
# ----------------------------------------------------------------
function Assert-DiskSpace {
    param(
        [Parameter(Mandatory = $true)][string]$TargetPath,
        [Parameter(Mandatory = $true)][long]$RequiredGB
    )
    $check = $TargetPath
    while ($check -and -not (Test-Path $check)) {
        $check = Split-Path $check -Parent
    }
    if (-not $check) { return }

    $driveLetter = (Split-Path $check -Qualifier).TrimEnd(':')
    $drive = Get-PSDrive -Name $driveLetter -ErrorAction SilentlyContinue
    if (-not $drive) { return }

    $freeGB = [math]::Round($drive.Free / 1GB, 1)
    if ($freeGB -lt $RequiredGB) {
        Write-Log "`u{274C} Insufficient disk space on ${driveLetter}:" "Red" -IsError
        Write-Log "`u{274C} Required: ${RequiredGB} GB  |  Available: ${freeGB} GB" "Red" -IsError
        throw "Not enough disk space."
    }
    Write-Log "`u{2714} Disk space OK on ${driveLetter}: (${freeGB} GB free, ${RequiredGB} GB required)" "Green"
}

# ----------------------------------------------------------------
# ROLLBACK TRACKER
# ----------------------------------------------------------------
$script:CreatedDirectories = New-Object System.Collections.Generic.List[string]

function New-TrackedDirectory {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Force -Path $Path | Out-Null
        $script:CreatedDirectories.Add($Path)
        Write-Log "`u{2714} Created directory: $Path" "Green"
    } else {
        Write-Log "`u{2714} Directory already exists: $Path" "Green"
    }
}

function Invoke-Rollback {
    if ($script:CreatedDirectories.Count -eq 0) { return }
    Write-Log "`u{26A0} Rolling back - removing partially created directories..." "Yellow"
    $dirs = $script:CreatedDirectories.ToArray()
    [Array]::Reverse($dirs)
    foreach ($dir in $dirs) {
        if (Test-Path $dir) {
            Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
            Write-Log "  Removed: $dir" "Yellow"
        }
    }
}

# ----------------------------------------------------------------
# ARCHIVE EXTRACTION
# ----------------------------------------------------------------
function Extract-Archive {
    param(
        [Parameter(Mandatory = $true)][string]$ArchivePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [Parameter(Mandatory = $true)][PSCustomObject]$ToolInfo
    )
    try {
        New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null

        switch ($ToolInfo.Type) {

            "WinRAR" {
                & $ToolInfo.Tool x -y $ArchivePath "$DestinationPath\" | Out-Null
                if ($LASTEXITCODE -gt 1) { throw "WinRAR exited with code $LASTEXITCODE" }
            }

            "WinRARTarGz" {
                $tempDir = Join-Path $env:TEMP ("flutter_setup_" + [guid]::NewGuid().ToString())
                New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
                try {
                    & $ToolInfo.Tool x -y $ArchivePath "$tempDir\" | Out-Null
                    if ($LASTEXITCODE -gt 1) { throw "WinRAR .gz pass exited with code $LASTEXITCODE" }

                    $tar = Get-ChildItem $tempDir -File -Filter "*.tar" -ErrorAction SilentlyContinue |
                           Select-Object -First 1
                    if ($tar) {
                        & $ToolInfo.Tool x -y $tar.FullName "$DestinationPath\" | Out-Null
                        if ($LASTEXITCODE -gt 1) { throw "WinRAR .tar pass exited with code $LASTEXITCODE" }
                    } else {
                        Get-ChildItem $tempDir -Force | ForEach-Object {
                            Copy-Item $_.FullName $DestinationPath -Recurse -Force
                        }
                    }
                } finally {
                    Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue
                }
            }

            "SevenZip" {
                & $ToolInfo.Tool x $ArchivePath "-o$DestinationPath" -y | Out-Null
                if ($LASTEXITCODE -gt 1) { throw "7-Zip exited with code $LASTEXITCODE" }
            }

            "SevenZipTarGz" {
                $tempDir = Join-Path $env:TEMP ("flutter_setup_" + [guid]::NewGuid().ToString())
                New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
                try {
                    & $ToolInfo.Tool x $ArchivePath "-o$tempDir" -y | Out-Null
                    if ($LASTEXITCODE -gt 1) { throw "7-Zip .gz pass exited with code $LASTEXITCODE" }

                    $tar = Get-ChildItem $tempDir -File -Filter "*.tar" -ErrorAction SilentlyContinue |
                           Select-Object -First 1
                    if (-not $tar) { throw "No .tar payload found after extracting $ArchivePath" }

                    & $ToolInfo.Tool x $tar.FullName "-o$DestinationPath" -y | Out-Null
                    if ($LASTEXITCODE -gt 1) { throw "7-Zip .tar pass exited with code $LASTEXITCODE" }
                } finally {
                    Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue
                }
            }

            default { throw "Unsupported extraction type: $($ToolInfo.Type)" }
        }

        # Verify files were actually written to destination
        $items = Get-ChildItem -Path $DestinationPath -Force -ErrorAction SilentlyContinue
        if (-not $items -or $items.Count -eq 0) {
            throw "Extraction reported success but destination folder is empty: $DestinationPath"
        }

        Write-Log "`u{2714} Extracted: $([System.IO.Path]::GetFileName($ArchivePath)) ($($items.Count) items)" "Green"
        return $true
    } catch {
        Write-Log "`u{274C} Extraction failed [$([System.IO.Path]::GetFileName($ArchivePath))]: $($_.Exception.Message)" "Red" -IsError
        return $false
    }
}

# ----------------------------------------------------------------
# PARALLEL EXTRACTION HELPERS
# ----------------------------------------------------------------
function Test-ParallelEligible {
    param([Parameter(Mandatory = $true)][PSCustomObject]$ToolInfo)
    return ($ToolInfo.Type -eq "WinRAR")
}

function Start-ParallelExtraction {
    param(
        [Parameter(Mandatory = $true)][string]$TaskName,
        [Parameter(Mandatory = $true)][string]$ArchivePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [Parameter(Mandatory = $true)][PSCustomObject]$ToolInfo
    )
    try {
        New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null
        $proc = Start-Process -FilePath $ToolInfo.Tool `
                              -ArgumentList @("x", "-y", $ArchivePath, "$DestinationPath\") `
                              -PassThru -WindowStyle Minimized
        return [PSCustomObject]@{
            Name            = $TaskName
            ArchivePath     = $ArchivePath
            DestinationPath = $DestinationPath
            Process         = $proc
            StartTime       = [datetime]::UtcNow
        }
    } catch {
        Write-Log "`u{274C} Could not start parallel task '$TaskName': $($_.Exception.Message)" "Red" -IsError
        return $null
    }
}

function Wait-ParallelExtractions {
    param(
        [Parameter(Mandatory = $true)][array]$Tasks,
        [int]$TimeoutSeconds = 600
    )
    if (-not $Tasks -or $Tasks.Count -eq 0) { return @() }

    $deadline = [datetime]::UtcNow.AddSeconds($TimeoutSeconds)
    $total    = $Tasks.Count

    while ($true) {
        $running   = @($Tasks | Where-Object { -not $_.Process.HasExited })
        $completed = $total - $running.Count

        if ($running.Count -eq 0) { break }

        if ([datetime]::UtcNow -gt $deadline) {
            Write-Log "`u{26A0} Timeout reached - killing stalled processes." "Yellow"
            foreach ($t in $running) {
                try { $t.Process.Kill() } catch { }
                Write-Log "`u{26A0} Killed stalled process for: $($t.Name)" "Yellow"
            }
            break
        }

        $names   = ($running | ForEach-Object { $_.Name }) -join ", "
        $percent = [int](($completed / $total) * 100)
        Write-Progress -Id 1 -Activity "Parallel extraction" `
                       -Status "$completed/$total done. Running: $names" `
                       -PercentComplete $percent
        Start-Sleep -Milliseconds 700
    }

    Write-Progress -Id 1 -Activity "Parallel extraction" -Completed

    $results = @()
    foreach ($t in $Tasks) {
        $code    = $t.Process.ExitCode
        $exitOk  = ($code -ge 0 -and $code -le 1)

        # Verify files were actually written - exit code alone is not enough
        # on slow machines where WinRAR may report success without completing
        $hasContent = $false
        if (Test-Path $t.DestinationPath) {
            $items = Get-ChildItem -Path $t.DestinationPath -Force -ErrorAction SilentlyContinue
            $hasContent = ($items -and $items.Count -gt 0)
        }

        $success = $exitOk -and $hasContent

        if ($exitOk -and -not $hasContent) {
            Write-Log "`u{26A0} $($t.Name): WinRAR exited OK but destination is empty - will retry sequentially." "Yellow"
        }

        $results += [PSCustomObject]@{
            Name            = $t.Name
            ArchivePath     = $t.ArchivePath
            DestinationPath = $t.DestinationPath
            ExitCode        = $code
            Success         = $success
        }
    }
    return $results
}

# ----------------------------------------------------------------
# ANDROID STUDIO INSTALLER
# ----------------------------------------------------------------
function Install-AndroidStudio {
    param(
        [Parameter(Mandatory = $true)][string]$InstallerPath,
        [string]$InstallPath = "C:\Program Files\Android"
    )
    try {
        New-TrackedDirectory -Path $InstallPath
        $ext = [System.IO.Path]::GetExtension($InstallerPath).ToLowerInvariant()

        if ($ext -eq ".exe") {
            Write-Log "Running Android Studio installer silently..." "Cyan"

            # Exit code 1223 = UAC cancelled / second elevation rejected.
            # Since this script already runs as Admin, the child installer
            # must NOT request another elevation (RunAs) - just inherit the
            # current token. Use -Verb Open (not RunAs) and hide the window.
            $p = Start-Process -FilePath $InstallerPath `
                               -ArgumentList "/S /D=`"$InstallPath`"" `
                               -Wait -PassThru -WindowStyle Hidden

            if ($p.ExitCode -eq 0) {
                Write-Log "`u{2714} Android Studio installed successfully." "Green"
                return $true
            }

            # Some NSIS installers return 1 on success (reboot required)
            if ($p.ExitCode -eq 1) {
                Write-Log "`u{26A0} Android Studio installed (reboot may be required)." "Yellow"
                return $true
            }

            Write-Log "`u{274C} Installer exited with code $($p.ExitCode)" "Red" -IsError
            return $false
        }

        Write-Log "Extracting Android Studio archive..." "Cyan"
        $toolInfo = Get-ExtractionToolInfo -ArchivePath $InstallerPath -Extractor $script:Extractor
        return Extract-Archive -ArchivePath $InstallerPath `
                               -DestinationPath $InstallPath `
                               -ToolInfo $toolInfo
    } catch {
        Write-Log "`u{274C} Android Studio error: $($_.Exception.Message)" "Red" -IsError
        return $false
    }
}

# ----------------------------------------------------------------
# EXISTING FLUTTER CHECK
# ----------------------------------------------------------------
function Confirm-FlutterOverwrite {
    param([Parameter(Mandatory = $true)][string]$DestinationPath)
    $existing = Join-Path $DestinationPath "flutter\bin\flutter.bat"
    if (-not (Test-Path $existing)) { return $true }

    Write-Log "`u{26A0} Existing Flutter installation detected at: $DestinationPath\flutter" "Yellow"

    if ($NonInteractive) {
        Write-Log "`u{26A0} NonInteractive mode - overwriting existing installation." "Yellow"
        return $true
    }

    $answer = Read-Host "Overwrite existing Flutter installation? (Y/N)"
    return ($answer -match '^[Yy]')
}

# ----------------------------------------------------------------
# HELPER: SELECT FIRST ARCHIVE WITH LOGGING
# ----------------------------------------------------------------
function Select-Archive {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][array]$Candidates
    )
    if ($Candidates.Count -eq 0) { return $null }
    if ($Candidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple $Label archives found - using: $($Candidates[0].Name)" "Yellow"
        foreach ($c in $Candidates) { Write-Log "  `u{2022} $($c.Name)" "Yellow" }
    }
    Write-Log "`u{2714} Selected $Label : $($Candidates[0].Name)" "Green"
    return $Candidates[0].FullName
}

# ----------------------------------------------------------------
# HELPER: QUEUE EXTRACTION TASK
# Uses script-scoped lists to avoid PS5 generic type param issues
# ----------------------------------------------------------------
function Add-ExtractionTask {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$Archive = "",
        [Parameter(Mandatory = $true)][string]$Destination,
        [bool]$AllowParallel = $true
    )
    if (-not $Archive -or $Archive -eq "") { return }

    $info = Get-ExtractionToolInfo -ArchivePath $Archive -Extractor $script:Extractor
    if (-not $info.Type) {
        Write-Log "`u{274C} No extraction tool for $Name - skipping." "Red" -IsError
        return
    }

    $task = [PSCustomObject]@{
        Name        = $Name
        Archive     = $Archive
        Destination = $Destination
        ToolInfo    = $info
    }

    if ($AllowParallel -and ($ExtractionMode -eq "Parallel") -and (Test-ParallelEligible $info)) {
        $script:ParallelTasks.Add($task)
        Write-Log "Queued parallel  : $Name" "Cyan"
    } else {
        $script:SequentialTasks.Add($task)
        Write-Log "Queued sequential: $Name" "Cyan"
    }
}

# ================================================================
# MAIN
# ================================================================
"========== Script started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==========" |
    Out-File -FilePath $logFile -Encoding UTF8

try {
    # Guard: PowerShell version
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Log "`u{274C} PowerShell 5 or higher is required." "Red" -IsError
        throw "Unsupported PowerShell version."
    }

    # Guard: Execution policy
    if ((Get-ExecutionPolicy) -eq "Restricted") {
        Write-Log "`u{274C} Execution policy is Restricted." "Red" -IsError
        Write-Log "Run: Set-ExecutionPolicy RemoteSigned -Scope CurrentUser" "Yellow"
        throw "Restricted execution policy."
    }

    # Resolve extractor
    Write-Log "Resolving extraction tool..." "Cyan"
    $script:Extractor = Resolve-Extractor -BasePath $scriptPath
    Write-Log "`u{2714} Extractor: $($script:Extractor.Type) - $($script:Extractor.Path)" "Green"

    # Log configuration
    Write-Log "Mode                  : $Mode"                   "Cyan"
    Write-Log "Extraction mode       : $ExtractionMode"         "Cyan"
    Write-Log "Max parallel          : $MaxParallelExtractions" "Cyan"
    Write-Log "Archive strategy      : $ArchiveStrategy"        "Cyan"
    Write-Log "PATH scope            : $PathScope"              "Cyan"
    Write-Log "Flutter root          : $FlutterRoot"            "Cyan"
    Write-Log "Android SDK root      : $AndroidSdkRoot"         "Cyan"
    Write-Log "Script base path      : $scriptPath"             "Cyan"

    # Archive discovery
    $archiveExts = @("*.rar", "*.zip", "*.7z", "*.tar.gz")

    $flutterPatterns = $archiveExts | ForEach-Object { "flutter$_" }
    $flutterCandidates = @(Get-ArchiveCandidates $scriptPath $flutterPatterns $ArchiveStrategy)

    $asExts     = @("*.exe") + $archiveExts
    $asPatterns = $asExts | ForEach-Object { "android-studio$_" }
    $asCandidates = @(Get-ArchiveCandidates $scriptPath $asPatterns $ArchiveStrategy)

    $sdkCandidates = @()
    foreach ($prefix in @("android", "sdk")) {
        $pats  = $archiveExts | ForEach-Object { "$prefix$_" }
        $found = Get-ArchiveCandidates $scriptPath $pats $ArchiveStrategy
        foreach ($f in $found) {
            if ($f.Name -notlike "android-studio*") { $sdkCandidates += $f }
        }
    }
    if ($ArchiveStrategy -eq "Latest") {
        $sdkCandidates = @($sdkCandidates | Sort-Object LastWriteTime -Descending)
    } else {
        $sdkCandidates = @($sdkCandidates | Sort-Object Name)
    }

    $gradlePatterns   = $archiveExts | ForEach-Object { ".gradle$_" }
    $gradleCandidates = @(Get-ArchiveCandidates $scriptPath $gradlePatterns $ArchiveStrategy)

    # Select archives
    $flutterArchive       = Select-Archive "Flutter"        $flutterCandidates
    $androidStudioArchive = Select-Archive "Android Studio" $asCandidates
    $androidSdkArchive    = Select-Archive "Android SDK"    $sdkCandidates
    $gradleArchive        = Select-Archive "Gradle"         $gradleCandidates

    # Required archive validation
    if (-not $flutterArchive) {
        Write-Log "`u{274C} No Flutter archive found (flutter*.rar / *.zip / *.7z / *.tar.gz)." "Red" -IsError
        throw "Flutter archive missing."
    }
    if (-not $androidStudioArchive) {
        Write-Log "`u{26A0} No Android Studio file - installation will be skipped." "Yellow"
    }
    if ($Mode -eq "Offline") {
        if (-not $androidSdkArchive) {
            Write-Log "`u{26A0} No Android SDK archive - SDK extraction skipped." "Yellow"
        }
        if (-not $gradleArchive) {
            Write-Log "`u{26A0} No Gradle archive - dependencies will download on first build." "Yellow"
        }
    }

    # Destination paths
    $flutterDest       = $FlutterRoot
    $gradleDest        = $env:USERPROFILE
    $androidStudioDest = "C:\Program Files\Android"
    $androidSdkDest    = $AndroidSdkRoot

    # Disk space check
    $requiredGB = 2
    if ($androidStudioArchive)                       { $requiredGB += 2 }
    if ($Mode -eq "Offline" -and $androidSdkArchive) { $requiredGB += 6 }
    if ($Mode -eq "Offline" -and $gradleArchive)     { $requiredGB += 2 }

    Write-Log "Checking disk space (need ~${requiredGB} GB)..." "Cyan"
    Assert-DiskSpace -TargetPath $flutterDest -RequiredGB $requiredGB

    # Existing Flutter check
    if (-not (Confirm-FlutterOverwrite -DestinationPath $flutterDest)) {
        Write-Log "Installation cancelled by user." "Yellow"
        exit 0
    }

    # Create destination directories
    New-TrackedDirectory -Path $flutterDest
    New-TrackedDirectory -Path $gradleDest
    if ($androidStudioArchive)                       { New-TrackedDirectory -Path $androidStudioDest }
    if ($Mode -eq "Offline" -and $androidSdkArchive) { New-TrackedDirectory -Path $androidSdkDest }

    # Build extraction task lists
    $script:ParallelTasks   = New-Object System.Collections.Generic.List[PSCustomObject]
    $script:SequentialTasks = New-Object System.Collections.Generic.List[PSCustomObject]

    Write-Log "`n[Stage 1/5] Planning extraction tasks..." "Cyan"

    Add-ExtractionTask -Name "Flutter" `
                       -Archive $flutterArchive `
                       -Destination $flutterDest `
                       -AllowParallel $true

    if ($androidSdkArchive) {
        Add-ExtractionTask -Name "Android SDK" `
                           -Archive $androidSdkArchive `
                           -Destination $androidSdkDest `
                           -AllowParallel ($Mode -eq "Offline")
    }

    if ($gradleArchive) {
        Add-ExtractionTask -Name "Gradle" `
                           -Archive $gradleArchive `
                           -Destination $gradleDest `
                           -AllowParallel ($Mode -eq "Offline")
    }

    # Parallel extraction
    $flutterSuccess    = $false
    $androidSdkSuccess = $false
    $gradleSuccess     = $false

    if ($script:ParallelTasks.Count -gt 0) {
        Write-Log "`n[Stage 2/5] Running parallel extractions..." "Cyan"
        $batchSize = [Math]::Max(1, $MaxParallelExtractions)
        $i = 0

        while ($i -lt $script:ParallelTasks.Count) {
            $batch   = @($script:ParallelTasks | Select-Object -Skip $i -First $batchSize)
            $running = New-Object System.Collections.Generic.List[PSCustomObject]

            foreach ($t in $batch) {
                $proc = Start-ParallelExtraction $t.Name $t.Archive $t.Destination $t.ToolInfo
                if ($proc) {
                    $running.Add($proc)
                } else {
                    $script:SequentialTasks.Add($t)
                }
            }

            $results = Wait-ParallelExtractions -Tasks $running.ToArray()
            foreach ($r in $results) {
                if ($r.Success) {
                    Write-Log "`u{2714} Parallel done: $($r.Name)" "Green"
                } else {
                    Write-Log "`u{26A0} Parallel failed: $($r.Name) (exit $($r.ExitCode)) - moving to sequential." "Yellow"
                    $orig = $script:ParallelTasks | Where-Object { $_.Name -eq $r.Name } | Select-Object -First 1
                    if ($orig) { $script:SequentialTasks.Add($orig) }
                }
                switch ($r.Name) {
                    "Flutter"     { $flutterSuccess    = $r.Success }
                    "Android SDK" { $androidSdkSuccess = $r.Success }
                    "Gradle"      { $gradleSuccess      = $r.Success }
                }
            }
            $i += $batchSize
        }
    }

    # Sequential extraction
    if ($script:SequentialTasks.Count -gt 0) {
        Write-Log "`n[Stage 3/5] Running sequential extractions..." "Cyan"

        foreach ($t in $script:SequentialTasks) {
            $alreadyDone = $false
            switch ($t.Name) {
                "Flutter"     { $alreadyDone = $flutterSuccess }
                "Android SDK" { $alreadyDone = $androidSdkSuccess }
                "Gradle"      { $alreadyDone = $gradleSuccess }
            }
            if ($alreadyDone) { continue }

            Write-Log "Extracting $($t.Name)..." "Cyan"
            $ok = Extract-Archive -ArchivePath $t.Archive `
                                  -DestinationPath $t.Destination `
                                  -ToolInfo $t.ToolInfo

            switch ($t.Name) {
                "Flutter" {
                    $flutterSuccess = $ok
                    if (-not $ok) {
                        Write-Log "`u{274C} Flutter extraction failed." "Red" -IsError
                        Invoke-Rollback
                        throw "Flutter extraction failed."
                    }
                }
                "Android SDK" {
                    $androidSdkSuccess = $ok
                    if (-not $ok) {
                        Write-Log "`u{26A0} Android SDK extraction had issues - continuing." "Yellow"
                    }
                }
                "Gradle" {
                    $gradleSuccess = $ok
                    if (-not $ok) {
                        Write-Log "`u{26A0} Gradle extraction had issues - continuing." "Yellow"
                    }
                }
            }
        }
    }

    if (-not $flutterSuccess) {
        Invoke-Rollback
        throw "Flutter extraction failed - cannot continue."
    }

    # Android Studio
    $androidStudioSuccess = $false
    if ($androidStudioArchive) {
        Write-Log "`n[Stage 4/5] Installing Android Studio..." "Cyan"
        $androidStudioSuccess = Install-AndroidStudio -InstallerPath $androidStudioArchive `
                                                      -InstallPath $androidStudioDest
        if (-not $androidStudioSuccess) {
            Write-Log "`u{26A0} Android Studio installation had issues - continuing." "Yellow"
        }
    }

    # Environment variables
    Write-Log "`n[Stage 5/5] Updating environment variables..." "Cyan"

    Remove-FlutterFromPath -Scope $PathScope
    $flutterBin = Join-Path $FlutterRoot "flutter\bin"
    $addedPaths = @(Add-PathEntries -Entries @($flutterBin) -Scope $PathScope)
    if ($addedPaths.Count -gt 0) {
        foreach ($p in $addedPaths) { Write-Log "`u{2714} Added to PATH ($PathScope): $p" "Green" }
    } else {
        Write-Log "`u{2714} flutter\bin already in PATH or path not found." "Yellow"
    }

    # Android SDK home
    $androidHome    = $null
    $sdkSearchPaths = @(
        $androidSdkDest,
        (Join-Path $androidSdkDest "Sdk"),
        (Join-Path $androidSdkDest "sdk"),
        (Join-Path $androidSdkDest "android-sdk")
    ) | Select-Object -Unique

    $sdkCondition = ($Mode -eq "Offline" -and $androidSdkSuccess) -or
                    ($Mode -eq "Official" -and (Test-Path $androidSdkDest))

    if ($sdkCondition) {
        foreach ($path in $sdkSearchPaths) {
            if (Test-Path $path) {
                $androidHome = $path
                Write-Log "`u{2714} Android SDK detected at: $androidHome" "Green"
                break
            }
        }
    } elseif ($Mode -eq "Official") {
        Write-Log "`u{26A0} Android SDK not found at $androidSdkDest - install via SDK Manager." "Yellow"
    } elseif ($androidSdkArchive) {
        Write-Log "`u{26A0} SDK extraction failed - ANDROID_HOME not set." "Yellow"
    } else {
        Write-Log "`u{26A0} No SDK archive - ANDROID_HOME not set." "Yellow"
    }

    if ($androidHome) {
        $currentAndroidHome = [Environment]::GetEnvironmentVariable("ANDROID_HOME", $PathScope)
        if ($currentAndroidHome -ne $androidHome) {
            [Environment]::SetEnvironmentVariable("ANDROID_HOME", $androidHome, $PathScope)
            Write-Log "`u{2714} ANDROID_HOME set to: $androidHome ($PathScope)" "Green"
        } else {
            Write-Log "`u{2714} ANDROID_HOME already correct." "Yellow"
        }

        $sdkTools = @(
            (Join-Path $androidHome "platform-tools"),
            (Join-Path $androidHome "cmdline-tools\latest\bin"),
            (Join-Path $androidHome "emulator"),
            (Join-Path $androidHome "tools"),
            (Join-Path $androidHome "tools\bin")
        )
        $addedSdk = @(Add-PathEntries -Entries $sdkTools -Scope $PathScope)
        if ($addedSdk.Count -gt 0) {
            foreach ($p in $addedSdk) { Write-Log "`u{2714} Added SDK path ($PathScope): $p" "Green" }
        } else {
            Write-Log "`u{2714} No new Android SDK paths to add." "Yellow"
        }
    }

    # Summary
    Write-Log "`n========== Setup Summary ==========" "Cyan"
    Write-Log "  Mode          : $Mode"                      "White"
    Write-Log "  PATH scope    : $PathScope"                 "White"
    Write-Log "  Extractor     : $($script:Extractor.Type)" "White"
    Write-Log "  Flutter       : $flutterDest"               "White"

    if ($androidStudioArchive) {
        if ($androidStudioSuccess) {
            Write-Log "  Android Studio: $androidStudioDest" "White"
        } else {
            Write-Log "  Android Studio: Failed" "Yellow"
        }
    } else {
        Write-Log "  Android Studio: Skipped (no archive)" "Yellow"
    }

    if ($androidHome) {
        Write-Log "  Android SDK   : $androidHome" "White"
        Write-Log "  ANDROID_HOME  : $androidHome" "White"
    } elseif ($Mode -eq "Official") {
        Write-Log "  Android SDK   : Managed by SDK Manager" "Yellow"
    } else {
        Write-Log "  Android SDK   : Not installed" "Yellow"
    }

    if ($Mode -eq "Offline" -and $gradleArchive) {
        if ($gradleSuccess) {
            Write-Log "  Gradle cache  : $gradleDest" "White"
        } else {
            Write-Log "  Gradle cache  : Failed" "Yellow"
        }
    } elseif ($Mode -eq "Offline") {
        Write-Log "  Gradle cache  : Will download on first build" "Yellow"
    }

    Write-Log "`n`u{26A0} Restart PowerShell (or your PC) to apply PATH changes." "Yellow"
    Write-Log "Verify your installation:" "Cyan"
    Write-Log "  flutter --version" "White"
    Write-Log "  dart --version"    "White"
    Write-Log "  flutter doctor"    "White"

    if ($Mode -eq "Official") {
        Write-Log "`nOfficial mode next steps:" "Cyan"
        Write-Log "  1. Open Android Studio"               "White"
        Write-Log "  2. Install SDK via SDK Manager"       "White"
        Write-Log "  3. flutter doctor --android-licenses" "White"
    }

} catch {
    Write-Log "`u{203C} Fatal error: $($_.Exception.Message)" "Red" -IsError
} finally {
    "========== Script finished $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==========" |
        Add-Content -Path $logFile -Encoding UTF8

    if (-not $global:HasError -and -not $KeepLog) {
        Remove-Item $logFile -Force -ErrorAction SilentlyContinue
        Write-Host "`u{1F5D1}  Log deleted (no errors)." -ForegroundColor Cyan
    } else {
        Write-Host "`u{1F4C4}  Log saved: $logFile" -ForegroundColor Yellow
    }

    if (-not $global:HasError) {
        Write-Host ""
        Write-Host "Flutter Development Environment - Setup Complete!" -ForegroundColor Magenta
        Write-Host "Your environment is ready for Flutter development."  -ForegroundColor Green
        Write-Host ""
        Write-Host "Create your first project : flutter create my_app"  -ForegroundColor Yellow
        Write-Host "Check the installation    : flutter doctor"          -ForegroundColor Yellow
        Write-Host ""
        Write-Host "Happy coding and welcome to the Flutter community!"  -ForegroundColor Green
        Write-Host ""
    }
}