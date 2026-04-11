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

    [switch]$NonInteractive,
    [switch]$KeepLog
)

# Self-elevate the script if required
if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')) {

    # script path
    $script = $MyInvocation.MyCommand.Path

    # pass any arguments exactly as provided
    $psArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $script) + $MyInvocation.UnboundArguments

    # start the new process with Admin permissions
    Start-Process -FilePath "powershell.exe" -ArgumentList $psArgs -Verb RunAs

    # stop the current script
    exit
}
# add check for existing flutter installation and back it up
# Set execution policy for current process
# Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process

# Script path and log file
$scriptPath = Split-Path -Parent $MyInvocation.MyCommand.Definition
$logFile = Join-Path $scriptPath "setup_log.txt"
$global:HasError = $false

# Logging function
function Write-Log {
    param(
        [string]$Message,
        [string]$Color = "White",
        [switch]$IsError
    )
    $time = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $entry = "$time - $Message"
    Write-Host $Message -ForegroundColor $Color
    Add-Content -Path $logFile -Value $entry
    if ($IsError) { $global:HasError = $true }
}

# Return full archive extension and correctly detect .tar.gz
function Get-ArchiveExtension {
    param([string]$ArchivePath)

    if ($ArchivePath.ToLower().EndsWith(".tar.gz")) {
        return ".tar.gz"
    }

    return [System.IO.Path]::GetExtension($ArchivePath).ToLower()
}

# Locate a CLI tool from PATH first, then known installation directories
function Find-ToolInPaths {
    param(
        [string]$CommandName,
        [string[]]$FallbackPaths
    )

    $command = Get-Command $CommandName -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    foreach ($path in $FallbackPaths) {
        if (Test-Path $path) {
            return $path
        }
    }

    return $null
}

function Get-WinRARPath {
    # Prefer WinRAR.exe because it can extract ZIP/7z/tar.gz reliably.
    $winrarGui = Find-ToolInPaths -CommandName "WinRAR.exe" -FallbackPaths @(
        "C:\Program Files\WinRAR\WinRAR.exe",
        "C:\Program Files (x86)\WinRAR\WinRAR.exe"
    )

    if ($winrarGui) {
        return $winrarGui
    }

    # Fallback to rar.exe when WinRAR.exe is unavailable.
    return Find-ToolInPaths -CommandName "rar.exe" -FallbackPaths @(
        "C:\Program Files\WinRAR\rar.exe",
        "C:\Program Files (x86)\WinRAR\rar.exe"
    )
}

function Get-WinRARInstaller {
    param([string]$BasePath)

    $installerPatterns = @("winrar*.exe", "wrar*.exe")
    $candidates = foreach ($pattern in $installerPatterns) {
        Get-ChildItem -Path $BasePath -File -Filter $pattern -ErrorAction SilentlyContinue
    }

    if (-not $candidates) {
        return $null
    }

    $unique = @($candidates | Sort-Object FullName -Unique | Sort-Object Name)
    return $unique[0].FullName
}

function Ensure-WinRAR {
    param([string]$BasePath)

    $winrarPath = Get-WinRARPath
    if ($winrarPath) {
        Write-Log "`u{2714} WinRAR already installed: $winrarPath" "Green"
        return $winrarPath
    }

    $installerPath = Get-WinRARInstaller -BasePath $BasePath
    if (-not $installerPath) {
        Write-Log "`u{274C} WinRAR is not installed and no installer was found in script directory." "Red" -IsError
        Write-Log "`u{274C} Please place a WinRAR installer (winrar*.exe or wrar*.exe) next to setup.ps1 and rerun." "Red" -IsError
        throw
    }

    Write-Log "WinRAR not found. Installing silently from: $installerPath" "Cyan"
    $process = Start-Process -FilePath $installerPath -ArgumentList "/S" -Wait -PassThru -NoNewWindow

    if ($process.ExitCode -ne 0) {
        Write-Log "`u{26A0} WinRAR installer returned exit code: $($process.ExitCode). Verifying installation path..." "Yellow"
    }

    $winrarPath = Get-WinRARPath
    if (-not $winrarPath) {
        Write-Log "`u{274C} WinRAR installation could not be verified. Extraction is WinRAR-only in this script." "Red" -IsError
        throw
    }

    Write-Log "`u{2714} WinRAR installed successfully: $winrarPath" "Green"
    return $winrarPath
}

# Return extraction strategy for a specific archive path
function Get-ExtractionTool {
    param([string]$ArchivePath)

    $extension = Get-ArchiveExtension -ArchivePath $ArchivePath
    $result = @{
        Extension = $extension
        Tool = $null
        Type = $null
    }

    $supportedByScript = @(".zip", ".rar", ".7z", ".tar.gz")
    if ($supportedByScript -contains $extension) {
        $winrarPath = $global:WinRARPath
        if (-not $winrarPath) {
            $winrarPath = Get-WinRARPath
        }

        if ($winrarPath) {
            $result.Tool = $winrarPath
            $result.Type = "WinRAR"
        }
    }

    return $result
}

# Discover archive candidates and return deterministic ordering
function Get-ArchiveCandidates {
    param(
        [string]$BasePath,
        [string[]]$Patterns,
        [ValidateSet("Latest", "Alphabetical")]
        [string]$Strategy = "Alphabetical"
    )

    $candidates = foreach ($pattern in $Patterns) {
        Get-ChildItem -Path $BasePath -File -Filter $pattern -ErrorAction SilentlyContinue
    }

    if (-not $candidates) {
        return @()
    }

    $uniqueCandidates = $candidates | Sort-Object FullName -Unique

    if ($Strategy -eq "Latest") {
        return @($uniqueCandidates | Sort-Object -Property LastWriteTime, Name -Descending)
    }

    return @($uniqueCandidates | Sort-Object Name)
}

function Get-PathKey {
    param([string]$PathValue)

    return $PathValue.Trim().TrimEnd('\\').ToLowerInvariant()
}

# Append entries to PATH safely, deduplicating existing values
function Add-PathEntries {
    param(
        [string[]]$Entries,
        [ValidateSet("User", "Machine")]
        [string]$Scope = "User"
    )

    $currentRawPath = [Environment]::GetEnvironmentVariable("Path", $Scope)
    $currentEntries = @()
    if ($currentRawPath) {
        $currentEntries = $currentRawPath -split ';'
    }

    $orderedPath = New-Object System.Collections.Generic.List[string]
    $seen = @{}

    foreach ($entry in $currentEntries) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $trimmed = $entry.Trim().TrimEnd('\\')
        $key = Get-PathKey -PathValue $trimmed
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $orderedPath.Add($trimmed)
        }
    }

    $added = New-Object System.Collections.Generic.List[string]
    foreach ($entry in $Entries) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $trimmed = $entry.Trim().TrimEnd('\\')
        if (-not (Test-Path $trimmed)) {
            continue
        }

        $key = Get-PathKey -PathValue $trimmed
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $orderedPath.Add($trimmed)
            $added.Add($trimmed)
        }
    }

    [Environment]::SetEnvironmentVariable("Path", ($orderedPath -join ';'), $Scope)
    return $added.ToArray()
}

# Function to install Android Studio
function Install-AndroidStudio {
    param(
        [string]$InstallerPath,
        [string]$InstallPath = "C:\Program Files\Android"
    )

    try {
        Write-Log "Installing Android Studio to $InstallPath..." "Cyan"

        # Create installation directory if it doesn't exist
        if (-not (Test-Path $InstallPath)) {
            New-Item -ItemType Directory -Force -Path $InstallPath | Out-Null
            Write-Log "`u{2714} Created installation directory: $InstallPath" "Green"
        }

        # Check if it's an executable installer
        $extension = [System.IO.Path]::GetExtension($InstallerPath).ToLower()

        if ($extension -eq ".exe") {
            # Run silent installation for .exe files
            Write-Log "Running Android Studio installer silently..." "Cyan"
            $process = Start-Process -FilePath $InstallerPath -ArgumentList "/S", "/D=$InstallPath" -Wait -PassThru -NoNewWindow

            if ($process.ExitCode -eq 0) {
                Write-Log "`u{2714} Android Studio installed successfully" "Green"
                return $true
            }

            Write-Log "`u{274C} Android Studio installation failed with exit code: $($process.ExitCode)" "Red" -IsError
            return $false
        }

        # For archive files, extract them
        Write-Log "Extracting Android Studio archive..." "Cyan"
        return Extract-Archive -ArchivePath $InstallerPath -DestinationPath $InstallPath
    }
    catch {
        Write-Log "`u{274C} Error installing Android Studio: $($_.Exception.Message)" "Red" -IsError
        return $false
    }
}

# Function to extract archives with robust tool handling
function Extract-Archive {
    param(
        [string]$ArchivePath,
        [string]$DestinationPath,
        [hashtable]$ToolInfo = $null
    )

    try {
        if (-not $ToolInfo) {
            $ToolInfo = Get-ExtractionTool -ArchivePath $ArchivePath
        }

        if (-not $ToolInfo -or -not $ToolInfo.Type) {
            Write-Log "`u{274C} No suitable extraction tool found for archive: $ArchivePath" "Red" -IsError
            return $false
        }

        # Create destination directory
        New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null

        switch ($ToolInfo.Type) {
            "PowerShellZip" {
                Expand-Archive -Path $ArchivePath -DestinationPath $DestinationPath -Force -ErrorAction Stop
            }

            "Tar" {
                & $ToolInfo.Tool -xzf $ArchivePath -C $DestinationPath | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    throw "tar failed with exit code $LASTEXITCODE"
                }
            }

            "WinRAR" {
                $winrarArgsPrefix = @()

                if ($ToolInfo.Extension -eq ".tar.gz") {
                    $tempDir = Join-Path $env:TEMP ("flutter_setup_winrar_" + [guid]::NewGuid().ToString())
                    New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

                    try {
                        # Step 1: extract the .gz layer to temp
                        & $ToolInfo.Tool @winrarArgsPrefix x -y $ArchivePath "$tempDir\" | Out-Null
                        if ($LASTEXITCODE -gt 1) {
                            throw "WinRAR failed while extracting .gz layer. Exit code: $LASTEXITCODE"
                        }

                        # Step 2: if .tar payload exists, extract it to destination
                        $tarFile = Get-ChildItem -Path $tempDir -File -Filter "*.tar" -ErrorAction SilentlyContinue | Select-Object -First 1
                        if ($tarFile) {
                            & $ToolInfo.Tool @winrarArgsPrefix x -y $tarFile.FullName "$DestinationPath\" | Out-Null
                            if ($LASTEXITCODE -gt 1) {
                                throw "WinRAR failed while extracting .tar payload. Exit code: $LASTEXITCODE"
                            }
                        }
                        else {
                            # Some WinRAR versions extract tar.gz directly; copy extracted items if present.
                            $tempItems = Get-ChildItem -Path $tempDir -Force -ErrorAction SilentlyContinue
                            foreach ($item in $tempItems) {
                                Copy-Item -Path $item.FullName -Destination $DestinationPath -Recurse -Force
                            }
                        }
                    }
                    finally {
                        if (Test-Path $tempDir) {
                            Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
                        }
                    }
                }
                else {
                    & $ToolInfo.Tool @winrarArgsPrefix x -y $ArchivePath "$DestinationPath\" | Out-Null
                    if ($LASTEXITCODE -gt 1) {
                        throw "WinRAR failed with exit code $LASTEXITCODE"
                    }
                }
            }

            "SevenZip" {
                & $ToolInfo.Tool x $ArchivePath "-o$DestinationPath" -y | Out-Null
                if ($LASTEXITCODE -gt 1) {
                    throw "7-Zip failed with exit code $LASTEXITCODE"
                }
            }

            "SevenZipTarGz" {
                $tempDir = Join-Path $env:TEMP ("flutter_setup_" + [guid]::NewGuid().ToString())
                New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

                try {
                    # Step 1: extract .gz layer to temp
                    & $ToolInfo.Tool x $ArchivePath "-o$tempDir" -y | Out-Null
                    if ($LASTEXITCODE -gt 1) {
                        throw "7-Zip failed while extracting .gz layer. Exit code: $LASTEXITCODE"
                    }

                    # Step 2: locate produced .tar and extract it to destination
                    $tarFile = Get-ChildItem -Path $tempDir -File -Filter "*.tar" -ErrorAction SilentlyContinue | Select-Object -First 1
                    if (-not $tarFile) {
                        throw "Unable to find .tar payload after extracting $ArchivePath"
                    }

                    & $ToolInfo.Tool x $tarFile.FullName "-o$DestinationPath" -y | Out-Null
                    if ($LASTEXITCODE -gt 1) {
                        throw "7-Zip failed while extracting .tar payload. Exit code: $LASTEXITCODE"
                    }
                }
                finally {
                    if (Test-Path $tempDir) {
                        Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
            }

            default {
                throw "Unsupported extraction type: $($ToolInfo.Type)"
            }
        }

        Write-Log "`u{2714} Archive extracted successfully: $([System.IO.Path]::GetFileName($ArchivePath))" "Green"
        return $true
    }
    catch {
        Write-Log "`u{274C} Error extracting archive: $($_.Exception.Message)" "Red" -IsError
        return $false
    }
}

function Start-WinRARExtractionProcess {
    param(
        [string]$TaskName,
        [string]$ArchivePath,
        [string]$DestinationPath,
        [hashtable]$ToolInfo
    )

    if (-not $ToolInfo -or $ToolInfo.Type -ne "WinRAR") {
        return $null
    }

    if ($ToolInfo.Extension -eq ".tar.gz") {
        # .tar.gz needs two extraction passes, keep it in sequential flow.
        return $null
    }

    try {
        New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null

        $winrarArgs = @()
        $winrarArgs += @("x", "-y", $ArchivePath, "$DestinationPath\")

        # Keep extraction windows visible for the user during parallel runs.
        $process = Start-Process -FilePath $ToolInfo.Tool -ArgumentList $winrarArgs -PassThru -WindowStyle Normal

        return [PSCustomObject]@{
            Name = $TaskName
            ArchivePath = $ArchivePath
            DestinationPath = $DestinationPath
            Process = $process
        }
    }
    catch {
        Write-Log "`u{274C} Failed to start parallel extraction task '$TaskName': $($_.Exception.Message)" "Red" -IsError
        return $null
    }
}

function Test-ParallelExtractionEligibility {
    param([hashtable]$ToolInfo)

    if (-not $ToolInfo) {
        return $false
    }

    if ($ToolInfo.Type -ne "WinRAR") {
        return $false
    }

    if ($ToolInfo.Extension -eq ".tar.gz") {
        # .tar.gz currently runs with a 2-step extraction flow.
        return $false
    }

    return $true
}

function Wait-WinRARExtractionProcesses {
    param([array]$Tasks)

    if (-not $Tasks -or $Tasks.Count -eq 0) {
        return @()
    }

    $total = $Tasks.Count
    while ($true) {
        $running = @($Tasks | Where-Object { -not $_.Process.HasExited })
        $completed = $total - $running.Count

        if ($running.Count -eq 0) {
            break
        }

        $runningNames = ($running | ForEach-Object { $_.Name }) -join ", "
        $percent = [int](($completed / $total) * 100)
        Write-Progress -Id 1 -Activity "Parallel archive extraction" -Status "$completed/$total completed. Running: $runningNames" -PercentComplete $percent
        Start-Sleep -Milliseconds 700
    }

    Write-Progress -Id 1 -Activity "Parallel archive extraction" -Completed

    $results = @()
    foreach ($task in $Tasks) {
        $exitCode = $task.Process.ExitCode
        $success = ($exitCode -le 1)
        $results += [PSCustomObject]@{
            Name = $task.Name
            ArchivePath = $task.ArchivePath
            DestinationPath = $task.DestinationPath
            ExitCode = $exitCode
            Success = $success
        }
    }

    return $results
}

# Start log
"========== Script started ==========" | Out-File -FilePath $logFile -Encoding utf8

try {
    # Add a check for PowerShell version
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Log "`u{274C} PowerShell version 5 or higher is required." "Red" -IsError
        throw
    }

    # Add a check for script execution policy
    $executionPolicy = Get-ExecutionPolicy
    if ($executionPolicy -eq "Restricted") {
        Write-Log "`u{274C} Script execution is restricted. Please change the execution policy using 'Set-ExecutionPolicy RemoteSigned' as Administrator." "Red" -IsError
        throw
    }

    # Ensure WinRAR is available (install from local installer if missing)
    Write-Log "Checking WinRAR availability..." "Cyan"
    $global:WinRARPath = Ensure-WinRAR -BasePath $scriptPath
    Write-Log "`u{2714} Archive extraction policy: WinRAR-only" "Green"

    # Find archives (supports Flutter, Android Studio, and Android SDK)
    $flutterArchive = $null
    $gradleArchive = $null
    $androidStudioArchive = $null
    $androidSdkArchive = $null

    Write-Log "Setup mode: $Mode" "Cyan"
    Write-Log "Extraction mode: $ExtractionMode" "Cyan"
    Write-Log "Max parallel extractions: $MaxParallelExtractions" "Cyan"
    Write-Log "Archive selection strategy: $ArchiveStrategy" "Cyan"
    Write-Log "PATH scope: $PathScope" "Cyan"

    # Flutter archive candidates
    $flutterPatterns = @("flutter*.rar", "flutter*.zip", "flutter*.7z", "flutter*.tar.gz")
    $flutterCandidates = @(Get-ArchiveCandidates -BasePath $scriptPath -Patterns $flutterPatterns -Strategy $ArchiveStrategy)

    if ($flutterCandidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Flutter archives found:" "Yellow"
        foreach ($file in $flutterCandidates) {
            Write-Log "`u{2022} $($file.Name)" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one by strategy ($ArchiveStrategy): $($flutterCandidates[0].Name)" "Yellow"
    }

    if ($flutterCandidates.Count -gt 0) {
        $flutterArchive = $flutterCandidates[0].FullName
        Write-Log "`u{2714} Selected Flutter archive: $($flutterCandidates[0].Name)" "Green"
    }

    # Android Studio archive candidates
    Write-Log "Searching for Android Studio files (android-studio*.*)..." "Cyan"
    $androidStudioPatterns = @("android-studio*.exe", "android-studio*.rar", "android-studio*.zip", "android-studio*.7z")
    $androidStudioCandidates = @(Get-ArchiveCandidates -BasePath $scriptPath -Patterns $androidStudioPatterns -Strategy $ArchiveStrategy)

    if ($androidStudioCandidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Android Studio files found:" "Yellow"
        foreach ($file in $androidStudioCandidates) {
            Write-Log "`u{2022} $($file.Name)" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one by strategy ($ArchiveStrategy): $($androidStudioCandidates[0].Name)" "Yellow"
    }

    if ($androidStudioCandidates.Count -gt 0) {
        $androidStudioArchive = $androidStudioCandidates[0].FullName
        Write-Log "`u{2714} Selected Android Studio file: $($androidStudioCandidates[0].Name)" "Green"
    }

    # Android SDK archive candidates (exclude android-studio*)
    Write-Log "Searching for Android SDK files (android*.rar/zip/7z or sdk*.rar/zip/7z, excluding android-studio*)..." "Cyan"
    $androidSdkPatterns = @("android*.rar", "android*.zip", "android*.7z", "sdk*.rar", "sdk*.zip", "sdk*.7z")
    $androidSdkCandidates = @(Get-ArchiveCandidates -BasePath $scriptPath -Patterns $androidSdkPatterns -Strategy $ArchiveStrategy | Where-Object {
        $_.Name -notlike "android-studio*" -and $_.Name -notlike "Android Studio*"
    })

    if ($ArchiveStrategy -eq "Latest") {
        $androidSdkCandidates = @($androidSdkCandidates | Sort-Object -Property LastWriteTime, Name -Descending)
    }
    else {
        $androidSdkCandidates = @($androidSdkCandidates | Sort-Object Name)
    }

    if ($androidSdkCandidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Android SDK archives found:" "Yellow"
        foreach ($file in $androidSdkCandidates) {
            Write-Log "`u{2022} $($file.Name)" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one by strategy ($ArchiveStrategy): $($androidSdkCandidates[0].Name)" "Yellow"
    }

    if ($androidSdkCandidates.Count -gt 0) {
        $androidSdkArchive = $androidSdkCandidates[0].FullName
        Write-Log "`u{2714} Selected Android SDK archive: $($androidSdkCandidates[0].Name)" "Green"
        Write-Log "`u{2714} Android SDK target path: $AndroidSdkRoot" "Green"
    }
    else {
        Write-Log "`u{26A0} No Android SDK archive found (excluding Android Studio files)" "Yellow"
    }

    # Gradle archive candidates
    $gradlePatterns = @(".gradle*.rar", ".gradle*.zip", ".gradle*.7z", ".gradle*.tar.gz")
    $gradleCandidates = @(Get-ArchiveCandidates -BasePath $scriptPath -Patterns $gradlePatterns -Strategy $ArchiveStrategy)

    if ($gradleCandidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Gradle archives found:" "Yellow"
        foreach ($file in $gradleCandidates) {
            Write-Log "`u{2022} $($file.Name)" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one by strategy ($ArchiveStrategy): $($gradleCandidates[0].Name)" "Yellow"
    }

    if ($gradleCandidates.Count -gt 0) {
        $gradleArchive = $gradleCandidates[0].FullName
        Write-Log "`u{2714} Selected Gradle archive: $($gradleCandidates[0].Name)" "Green"
    }

    # Required files
    if (-not $flutterArchive) {
        Write-Log "`u{274C} No Flutter archive found. Looking for files starting with 'flutter' (rar, zip, 7z, tar.gz)" "Red" -IsError
        throw
    }

    if (-not $androidStudioArchive) {
        Write-Log "`u{26A0} No Android Studio file found. Android Studio installation will be skipped." "Yellow"
    }

    if ($Mode -eq "Offline") {
        if (-not $androidSdkArchive) {
            Write-Log "`u{26A0} Offline mode: no Android SDK archive found. Android SDK extraction will be skipped." "Yellow"
        }

        if (-not $gradleArchive) {
            Write-Log "`u{26A0} Offline mode: no Gradle archive found. Gradle dependencies may download during first build." "Yellow"
        }
    }
    else {
        Write-Log "`u{26A0} Official mode: Android SDK extraction from archive is skipped. Use Android Studio SDK Manager." "Yellow"
        if ($gradleArchive) {
            Write-Log "`u{26A0} Official mode: Gradle archive provided but will be ignored." "Yellow"
        }
    }

    # Determine Flutter extraction tool
    $flutterToolInfo = Get-ExtractionTool -ArchivePath $flutterArchive
    if (-not $flutterToolInfo -or -not $flutterToolInfo.Type) {
        Write-Log "`u{274C} No suitable extraction tool found for $flutterArchive. This script requires WinRAR for archive extraction." "Red" -IsError
        throw
    }

    Write-Log "`u{2714} Using extraction tool: $($flutterToolInfo.Tool)" "Green"

    # Extraction paths (official-friendly defaults)
    $flutterDest = $FlutterRoot
    $gradleDest = $env:USERPROFILE
    $androidStudioDest = "C:\Program Files\Android"
    $androidSdkDest = $AndroidSdkRoot

    Write-Log "Flutter destination: $flutterDest" "Cyan"
    Write-Log "Android SDK destination: $androidSdkDest" "Cyan"

    # Ensure required destination directories exist
    $directories = @($flutterDest, $gradleDest)
    if ($androidStudioArchive) {
        $directories += $androidStudioDest
    }
    if ($Mode -eq "Offline" -and $androidSdkArchive) {
        $directories += $androidSdkDest
    }

    foreach ($dir in ($directories | Select-Object -Unique)) {
        if (-not (Test-Path $dir)) {
            try {
                New-Item -ItemType Directory -Force -Path $dir | Out-Null
                Write-Log "`u{2714} Created directory: $dir" "Green"
            }
            catch {
                Write-Log "`u{274C} Cannot create directory at $dir. Check permissions." "Red" -IsError
                throw
            }
        }
        else {
            Write-Log "`u{2714} Directory already exists: $dir" "Green"
        }
    }

    # Archive extraction phase
    $flutterSuccess = $false
    $androidSdkSuccess = $false
    $gradleSuccess = $false

    $parallelCandidates = @()
    $sequentialFallbackTasks = @()

    if ($Mode -eq "Offline" -and $ExtractionMode -eq "Parallel") {
        Write-Log "[Stage 1/5] Preparing parallel extraction set..." "Cyan"

        if (Test-ParallelExtractionEligibility -ToolInfo $flutterToolInfo) {
            $parallelCandidates += [PSCustomObject]@{
                Name = "Flutter"
                ArchivePath = $flutterArchive
                DestinationPath = $flutterDest
                ToolInfo = $flutterToolInfo
            }
            Write-Log "Queued for parallel extraction: Flutter" "Cyan"
        }
        else {
            $sequentialFallbackTasks += [PSCustomObject]@{
                Name = "Flutter"
                ArchivePath = $flutterArchive
                DestinationPath = $flutterDest
                ToolInfo = $flutterToolInfo
            }
        }

        if ($androidSdkArchive) {
            $sdkToolInfo = Get-ExtractionTool -ArchivePath $androidSdkArchive
            if (Test-ParallelExtractionEligibility -ToolInfo $sdkToolInfo) {
                $parallelCandidates += [PSCustomObject]@{
                    Name = "Android SDK"
                    ArchivePath = $androidSdkArchive
                    DestinationPath = $androidSdkDest
                    ToolInfo = $sdkToolInfo
                }
                Write-Log "Queued for parallel extraction: Android SDK" "Cyan"
            }
            else {
                $sequentialFallbackTasks += [PSCustomObject]@{
                    Name = "Android SDK"
                    ArchivePath = $androidSdkArchive
                    DestinationPath = $androidSdkDest
                    ToolInfo = $sdkToolInfo
                }
            }
        }

        if ($gradleArchive) {
            $gradleToolInfo = Get-ExtractionTool -ArchivePath $gradleArchive
            if (Test-ParallelExtractionEligibility -ToolInfo $gradleToolInfo) {
                $parallelCandidates += [PSCustomObject]@{
                    Name = "Gradle Cache"
                    ArchivePath = $gradleArchive
                    DestinationPath = $gradleDest
                    ToolInfo = $gradleToolInfo
                }
                Write-Log "Queued for parallel extraction: Gradle Cache" "Cyan"
            }
            else {
                $sequentialFallbackTasks += [PSCustomObject]@{
                    Name = "Gradle Cache"
                    ArchivePath = $gradleArchive
                    DestinationPath = $gradleDest
                    ToolInfo = $gradleToolInfo
                }
            }
        }
        elseif ($Mode -eq "Offline") {
            Write-Log "`u{26A0} Skipping Gradle extraction - dependencies may download automatically" "Yellow"
        }
    }
    else {
        Write-Log "[Stage 1/5] Running extraction in sequential mode..." "Cyan"

        $sequentialFallbackTasks += [PSCustomObject]@{
            Name = "Flutter"
            ArchivePath = $flutterArchive
            DestinationPath = $flutterDest
            ToolInfo = $flutterToolInfo
        }

        if ($Mode -eq "Offline" -and $androidSdkArchive) {
            $sdkToolInfo = Get-ExtractionTool -ArchivePath $androidSdkArchive
            $sequentialFallbackTasks += [PSCustomObject]@{
                Name = "Android SDK"
                ArchivePath = $androidSdkArchive
                DestinationPath = $androidSdkDest
                ToolInfo = $sdkToolInfo
            }
        }
        elseif ($Mode -eq "Official") {
            Write-Log "`u{26A0} Official mode: skipping Android SDK archive extraction." "Yellow"
        }

        if ($Mode -eq "Offline" -and $gradleArchive) {
            $gradleToolInfo = Get-ExtractionTool -ArchivePath $gradleArchive
            $sequentialFallbackTasks += [PSCustomObject]@{
                Name = "Gradle Cache"
                ArchivePath = $gradleArchive
                DestinationPath = $gradleDest
                ToolInfo = $gradleToolInfo
            }
        }
        elseif ($Mode -eq "Offline") {
            Write-Log "`u{26A0} Skipping Gradle extraction - dependencies may download automatically" "Yellow"
        }
    }

    if ($parallelCandidates.Count -gt 0) {
        Write-Log "[Stage 2/5] Running parallel archive extraction tasks..." "Cyan"

        $maxBatch = [Math]::Max(1, $MaxParallelExtractions)
        for ($i = 0; $i -lt $parallelCandidates.Count; $i += $maxBatch) {
            $batchDefinitions = @($parallelCandidates | Select-Object -Skip $i -First $maxBatch)
            $runningBatch = @()

            foreach ($definition in $batchDefinitions) {
                $startedTask = Start-WinRARExtractionProcess -TaskName $definition.Name -ArchivePath $definition.ArchivePath -DestinationPath $definition.DestinationPath -ToolInfo $definition.ToolInfo
                if ($startedTask) {
                    $runningBatch += $startedTask
                }
                else {
                    # If process start fails at runtime, fallback to sequential extraction.
                    $sequentialFallbackTasks += $definition
                    Write-Log "`u{26A0} Could not start parallel extraction for $($definition.Name); moved to sequential fallback." "Yellow"
                }
            }

            $batchResults = Wait-WinRARExtractionProcesses -Tasks $runningBatch

            foreach ($result in $batchResults) {
                if ($result.Success) {
                    Write-Log "`u{2714} Parallel extraction succeeded: $($result.Name)" "Green"
                }
                else {
                    Write-Log "`u{26A0} Parallel extraction failed: $($result.Name) (exit code $($result.ExitCode))" "Yellow"
                }

                if ($result.Name -eq "Flutter") {
                    $flutterSuccess = $result.Success
                }
                elseif ($result.Name -eq "Android SDK") {
                    $androidSdkSuccess = $result.Success
                }
                elseif ($result.Name -eq "Gradle Cache") {
                    $gradleSuccess = $result.Success
                }
            }
        }
    }

    foreach ($task in $sequentialFallbackTasks) {
        Write-Log "[Stage 3/5] Extracting $($task.Name) sequentially..." "Cyan"
        $taskSuccess = Extract-Archive -ArchivePath $task.ArchivePath -DestinationPath $task.DestinationPath -ToolInfo $task.ToolInfo

        if ($task.Name -eq "Flutter") {
            $flutterSuccess = $taskSuccess
            if ($taskSuccess) {
                Write-Log "`u{2714} Flutter extracted successfully" "Green"
            }
            else {
                Write-Log "`u{274C} Failed to extract Flutter archive" "Red" -IsError
            }
        }
        elseif ($task.Name -eq "Android SDK") {
            $androidSdkSuccess = $taskSuccess
            if ($taskSuccess) {
                Write-Log "`u{2714} Android SDK extracted successfully to: $androidSdkDest" "Green"
            }
            else {
                Write-Log "`u{26A0} Android SDK extraction encountered issues, but continuing..." "Yellow"
            }
        }
        elseif ($task.Name -eq "Gradle Cache") {
            $gradleSuccess = $taskSuccess
            if ($taskSuccess) {
                Write-Log "`u{2714} Gradle dependencies extracted successfully" "Green"
            }
            else {
                Write-Log "`u{26A0} Gradle extraction encountered issues, but continuing..." "Yellow"
            }
        }
    }

    if (-not $flutterSuccess) {
        Write-Log "`u{274C} Failed to extract Flutter archive" "Red" -IsError
        throw
    }

    # Install/Extract Android Studio (if available)
    $androidStudioSuccess = $false
    if ($androidStudioArchive) {
        Write-Log "[Stage 4/5] Processing Android Studio..." "Cyan"
        $androidStudioSuccess = Install-AndroidStudio -InstallerPath $androidStudioArchive -InstallPath $androidStudioDest

        if ($androidStudioSuccess) {
            Write-Log "`u{2714} Android Studio processed successfully" "Green"
        }
        else {
            Write-Log "`u{26A0} Android Studio installation encountered issues, but continuing..." "Yellow"
        }
    }

    # Update PATH and Environment Variables
    Write-Log "[Stage 5/5] Updating environment variables..." "Cyan"

    $envScope = $PathScope

    # Add Flutter to PATH safely
    $flutterBin = Join-Path $flutterDest "flutter\bin"
    $addedFlutterPaths = @(Add-PathEntries -Entries @($flutterBin) -Scope $envScope)
    if ($addedFlutterPaths.Count -gt 0) {
        foreach ($path in $addedFlutterPaths) {
            Write-Log "`u{2714} Added $path to PATH ($envScope scope)" "Green"
        }
    }
    else {
        Write-Log "`u{2714} flutter/bin already exists in PATH or was not found" "Yellow"
    }

    # Determine Android SDK home path
    $androidHome = $null
    $possibleSdkPaths = @(
        $androidSdkDest,
        (Join-Path $androidSdkDest "Sdk"),
        (Join-Path $androidSdkDest "sdk"),
        (Join-Path $androidSdkDest "android-sdk")
    ) | Select-Object -Unique

    if (($Mode -eq "Offline" -and $androidSdkSuccess) -or ($Mode -eq "Official" -and (Test-Path $androidSdkDest))) {
        foreach ($path in $possibleSdkPaths) {
            if (Test-Path $path) {
                $androidHome = $path
                Write-Log "`u{2714} Detected Android SDK at: $androidHome" "Green"
                break
            }
        }
    }
    elseif ($Mode -eq "Official") {
        Write-Log "`u{26A0} Android SDK not found yet at default path: $androidSdkDest" "Yellow"
        Write-Log "`u{26A0} Install SDK components from Android Studio SDK Manager, then rerun this script if needed." "Yellow"
    }
    elseif ($androidSdkArchive) {
        Write-Log "`u{26A0} Android SDK extraction failed, ANDROID_HOME not set" "Yellow"
    }
    else {
        Write-Log "`u{26A0} No Android SDK archive found, ANDROID_HOME not set" "Yellow"
    }

    if ($androidHome) {
        $currentAndroidHome = [Environment]::GetEnvironmentVariable("ANDROID_HOME", $envScope)

        if ($currentAndroidHome -ne $androidHome) {
            [Environment]::SetEnvironmentVariable("ANDROID_HOME", $androidHome, $envScope)
            Write-Log "`u{2714} Set ANDROID_HOME to: $androidHome ($envScope scope)" "Green"
        }
        else {
            Write-Log "`u{2714} ANDROID_HOME already set correctly to: $androidHome" "Yellow"
        }

        # Add modern and legacy Android SDK paths
        $androidSdkTools = @(
            (Join-Path $androidHome "platform-tools"),
            (Join-Path $androidHome "cmdline-tools\latest\bin"),
            (Join-Path $androidHome "emulator"),
            (Join-Path $androidHome "tools"),
            (Join-Path $androidHome "tools\bin")
        )

        $addedAndroidPaths = @(Add-PathEntries -Entries $androidSdkTools -Scope $envScope)
        if ($addedAndroidPaths.Count -gt 0) {
            foreach ($path in $addedAndroidPaths) {
                Write-Log "`u{2714} Added $path to PATH ($envScope scope)" "Green"
            }
        }
        else {
            Write-Log "`u{2714} No new Android SDK paths added to PATH" "Yellow"
        }
    }

    Write-Log "Setup completed successfully!" "Green"
    Write-Log "Summary of installations:" "Cyan"
    Write-Log "`u{2022} Mode: $Mode" "White"
    Write-Log "`u{2022} PATH scope: $envScope" "White"
    Write-Log "`u{2022} Flutter: Installed to $flutterDest" "White"

    if ($androidStudioArchive -and $androidStudioSuccess) {
        Write-Log "`u{2022} Android Studio: Installed to $androidStudioDest" "White"
    }
    else {
        Write-Log "`u{2022} Android Studio: Not installed (file not found or installation failed)" "Yellow"
    }

    if ($androidHome) {
        Write-Log "`u{2022} Android SDK: Detected at $androidHome" "White"
        Write-Log "`u{2022} ANDROID_HOME: Set to $androidHome" "White"
    }
    elseif ($Mode -eq "Official") {
        Write-Log "`u{2022} Android SDK: Managed by Android Studio SDK Manager (not extracted by script in Official mode)" "Yellow"
    }
    else {
        Write-Log "`u{2022} Android SDK: Not installed (archive not found or extraction failed)" "Yellow"
    }

    if ($Mode -eq "Offline" -and $gradleArchive -and $gradleSuccess) {
        Write-Log "`u{2022} Gradle: Extracted to $gradleDest" "White"
    }
    elseif ($Mode -eq "Offline") {
        Write-Log "`u{2022} Gradle: Will be downloaded automatically when needed" "Yellow"
    }

    Write-Log "`nIMPORTANT: Restart PowerShell or your PC to apply environment variable changes." "Yellow"
    Write-Log "Run verification commands:" "Cyan"
    Write-Log "`u{2022} flutter --version" "White"
    Write-Log "`u{2022} dart --version" "White"
    Write-Log "`u{2022} flutter doctor" "White"
    Write-Log "`u{2022} flutter doctor --android-licenses" "White"

    if ($Mode -eq "Official") {
        Write-Log "`nOfficial mode next steps:" "Cyan"
        Write-Log "`u{2022} Open Android Studio" "White"
        Write-Log "`u{2022} Install Android SDK components from SDK Manager" "White"
        Write-Log "`u{2022} Accept licenses with: flutter doctor --android-licenses" "White"
    }
}
catch {
    Write-Log "`u{203C} An error occurred during execution. Check log for details." "Red" -IsError
}
finally {
    "========== Script finished ==========" | Add-Content -Path $logFile -Encoding utf8

    if (-not $global:HasError -and -not $KeepLog) {
        # Delete log file if everything went fine and KeepLog was not requested
        Remove-Item $logFile -Force
        Write-Host "`u{1F5D1} Log file deleted (no errors)." -ForegroundColor Cyan
    }
    else {
        Write-Host "`u{1F4C4} Log file kept at: $logFile" -ForegroundColor Yellow
    }

    if (-not $global:HasError) {
        # Professional welcome message
        Write-Host "`n" -ForegroundColor Cyan
        Write-Host "🎉 Flutter Development Environment Setup Complete! 🎉" -ForegroundColor Magenta
        Write-Host "Your development environment is now ready for Flutter app development!" -ForegroundColor Green
        Write-Host "`n📱 You can now create amazing mobile applications with Flutter!" -ForegroundColor Cyan
        Write-Host "🚀 Start your first project with: flutter create my_app" -ForegroundColor Yellow
        Write-Host "🔧 Check your installation with: flutter doctor" -ForegroundColor Yellow
        Write-Host "`n💡 Happy coding and welcome to the Flutter community!" -ForegroundColor Green
        Write-Host "`n" -ForegroundColor Cyan
    }
}
