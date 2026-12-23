#Requires -Version 5.1
<#
.SYNOPSIS
    Universal Flutter Development Environment Installer for Windows (v2).

.DESCRIPTION
    Modular, idempotent, PowerShell 5.1-compatible installer for:
    Git, Flutter SDK, Android Studio, Android SDK, Gradle cache,
    VS Code (+ Flutter/Dart extensions), Android SDK Licenses, and Android Emulator.

    Works on any Windows 10/11 (64-bit) machine:
    - Local files first, automatic online fallback with SHA256 verification and folder caching.
    - Smart version comparison with 10-second timed prompts (defaults safely to existing/local).
    - Smart UAC: upfront elevation for split-token admins; non-admin user-space install for standard users.
    - Safe path redirection (C:\src) when %USERPROFILE% contains spaces or non-ASCII characters.
    - WinRAR-first extraction (with 7-Zip and portable UnRAR fallback; never Expand-Archive/tar.exe).
    - Registry-safe PATH updates preserving REG_EXPAND_SZ.
#>
[CmdletBinding()]
param(
    [ValidateSet("Offline", "Official")]
    [string]$Mode = "Offline",

    [ValidateSet("Latest", "Alphabetical")]
    [string]$ArchiveStrategy = "Latest",

    [ValidateSet("User", "Machine")]
    [string]$PathScope = "User",

    [string]$FlutterRoot = "",
    [string]$AndroidSdkRoot = "",

    [switch]$Force,
    [switch]$Update,
    [switch]$DryRun,
    [switch]$Offline,

    [ValidateRange(0, 120)]
    [int]$PromptTimeoutSeconds = 10,

    [string[]]$Skip = @(),

    [string]$ScriptBasePath = "",
    [switch]$NonInteractive
)

$ErrorActionPreference = "Stop"

# Resolve script base path (survives UAC re-launch where CWD can become System32)
$scriptRoot = if (-not [string]::IsNullOrWhiteSpace($ScriptBasePath) -and (Test-Path $ScriptBasePath)) {
    $ScriptBasePath
} else {
    $PSScriptRoot
}

# Load library modules
foreach ($libFile in @("Common.ps1", "EnvVars.ps1", "Archive.ps1", "Download.ps1", "Sources.ps1", "Preflight.ps1")) {
    . (Join-Path $scriptRoot "lib\$libFile")
}

# Load all 9 components + registry
foreach ($compFile in @("Git.ps1", "Flutter.ps1", "AndroidStudio.ps1", "AndroidSdk.ps1", "Gradle.ps1", "PubCache.ps1", "VSCode.ps1", "Licenses.ps1", "Emulator.ps1", "Registry.ps1")) {
    . (Join-Path $scriptRoot "components\$compFile")
}

function Ensure-ExtractorReady {
    param(
        [Parameter(Mandatory = $true)]$Ctx,
        [string]$SampleExtension = ".rar"
    )
    $existing = Find-ExtractorTool -ArchiveExtension $SampleExtension
    if ($existing) {
        Write-SetupLog -Message "Extractor ready: $($existing.Type) ($($existing.Path))" -Level OK
        return $existing
    }

    # 1. Try local WinRAR installer
    $localWinRar = Get-LocalWinRARInstaller -BasePath $Ctx.ScriptPath
    if ($localWinRar) {
        $elev = ($Ctx.ElevationType -ne "Full")
        $res = Install-WinRARSilent -InstallerPath $localWinRar -Elevate:$elev
        if ($res.Success) {
            return Find-ExtractorTool -ArchiveExtension $SampleExtension
        }
    }

    # 2. Try online WinRAR download if online
    if (-not $Ctx.Offline -and $Ctx.OnlineAvailable) {
        $wrInfo = Get-OnlineReleaseInfo -ComponentName "WinRAR"
        if ($wrInfo -and $wrInfo.Url) {
            $dl = Invoke-FileDownload -Url $wrInfo.Url -FileName $wrInfo.FileName -CacheDirectory $Ctx.ScriptPath
            if ($dl.Success) {
                $elev = ($Ctx.ElevationType -ne "Full")
                $res = Install-WinRARSilent -InstallerPath $dl.FilePath -Elevate:$elev
                if ($res.Success) {
                    return Find-ExtractorTool -ArchiveExtension $SampleExtension
                }
            }
        }
    }

    # 3. Fallback: 7-Zip if installed
    $sz = Get-SevenZipExecutable
    if ($sz) {
        Write-SetupLog -Message "Using 7-Zip fallback: $sz" -Level WARN
        return [PSCustomObject]@{ Type = "SevenZip"; Path = $sz }
    }

    # 4. Non-admin portable UnRAR.exe fallback for .rar if online
    if ($SampleExtension -eq ".rar" -and -not $Ctx.Offline -and $Ctx.OnlineAvailable) {
        $toolsDir = Join-Path $env:LOCALAPPDATA "FlutterSetup\tools"
        if (-not (Test-Path $toolsDir)) { New-Item -ItemType Directory -Path $toolsDir -Force | Out-Null }
        $unrarInfo = Get-OnlineReleaseInfo -ComponentName "UnRAR"
        if ($unrarInfo) {
            $dl = Invoke-FileDownload -Url $unrarInfo.Url -FileName $unrarInfo.FileName -CacheDirectory $toolsDir
            if ($dl.Success) {
                # unrarw64.exe is a self-extracting RARLab archive that unpacks UnRAR.exe silently with -s
                Invoke-ExternalProcess -FilePath $dl.FilePath -RawArguments "-s -d`"$toolsDir`"" -Hidden | Out-Null
                $u = Get-PortableUnRARExecutable
                if ($u) {
                    Write-SetupLog -Message "Using portable UnRAR.exe fallback: $u" -Level WARN
                    return [PSCustomObject]@{ Type = "UnRAR"; Path = $u }
                }
            }
        }
    }

    return $null
}

function Invoke-SelfElevateOnce {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptFile,
        [Parameter(Mandatory = $true)][string]$BasePath,
        [Parameter(Mandatory = $true)][hashtable]$BoundParams
    )
    $argList = New-Object System.Collections.Generic.List[string]
    $argList.Add("-NoProfile")
    $argList.Add("-ExecutionPolicy")
    $argList.Add("Bypass")
    $argList.Add("-File")
    $argList.Add((Format-QuotedArgument $ScriptFile))

    foreach ($kv in $BoundParams.GetEnumerator()) {
        if ($kv.Key -eq "ScriptBasePath") { continue }
        $val = $kv.Value
        if ($val -is [switch]) {
            if ($val.IsPresent) { $argList.Add("-$($kv.Key)") }
        } elseif ($val -is [string[]]) {
            if ($val.Count -gt 0) {
                $argList.Add("-$($kv.Key)")
                $argList.Add(($val -join ","))
            }
        } else {
            $argList.Add("-$($kv.Key)")
            $argList.Add((Format-QuotedArgument ([string]$val)))
        }
    }
    $argList.Add("-ScriptBasePath")
    $argList.Add((Format-QuotedArgument $BasePath))

    try {
        $proc = Start-Process -FilePath "powershell.exe" -ArgumentList ($argList -join " ") -Verb RunAs -PassThru -Wait
        return [PSCustomObject]@{ Launched = $true; ExitCode = $proc.ExitCode }
    } catch {
        return [PSCustomObject]@{ Launched = $false; ExitCode = 1223 }
    }
}

# ================================================================
# MAIN EXECUTION
# ================================================================
$logPath = Initialize-SetupLog
Reset-CreatedPaths

try {
    Write-SetupLog -Message "=== Stage 1/2: Preflight, Discovery & Planning ===" -Level STEP

    # 1. OS Architecture check
    $archInfo = Get-OsArchitectureInfo
    if (-not $archInfo.Is64Bit) {
        Write-SetupLog -Message "64-bit Windows is required for Flutter. Detected 32-bit OS." -Level FAIL
        throw "Unsupported 32-bit operating system."
    }
    if ($archInfo.IsArm64) {
        Write-SetupLog -Message "ARM64 Windows detected - x64 packages will run under Windows emulation." -Level WARN
    }

    # 2. Validate custom path arguments upfront before doing any work
    foreach ($pair in @(
        @{ Label = "FlutterRoot";    Val = $FlutterRoot;    Destructive = $false },
        @{ Label = "AndroidSdkRoot"; Val = $AndroidSdkRoot; Destructive = $true }
    )) {
        $valRes = Test-ValidInstallPath -Path $pair.Val -DisallowDestructiveRoot:$pair.Destructive
        if (-not $valRes.Valid) {
            Write-SetupLog -Message "Invalid -$($pair.Label) '$($pair.Val)': $($valRes.Error)" -Level FAIL
            throw "Invalid -$($pair.Label): $($valRes.Error)"
        }
        if ($valRes.Warning) {
            Write-SetupLog -Message "-$($pair.Label) warning: $($valRes.Warning)" -Level WARN
        }
    }

    # 3. Elevation & safe paths (plus overlap safety guard)
    $elevationType = Get-UserElevationType
    $paths = Get-SafeInstallPaths -CustomFlutterRoot $FlutterRoot -CustomAndroidSdkRoot $AndroidSdkRoot
    $comboRes = Test-InstallPathsSafeCombination -FlutterRoot $paths.FlutterRoot -AndroidSdkRoot $paths.AndroidSdkRoot
    if (-not $comboRes.Valid) {
        Write-SetupLog -Message "Unsafe install paths: $($comboRes.Error)" -Level FAIL
        throw $comboRes.Error
    }
    if ($paths.Redirected) {
        Write-SetupLog -Message "User profile contains spaces or non-ASCII characters. Redirecting install paths to C:\src." -Level WARN
    }

    # 3. Connectivity & Google/VPN check (fast 4s timeout, skipped if -Offline)
    $packagesRoot = Resolve-PackagesDirectory -EngineRoot $scriptRoot
    $onlineAvailable = $false
    $googleReachable = $false
    if ($Offline) {
        Write-SetupLog -Message "Offline mode enabled - using local packages in: $packagesRoot" -Level INFO
    } else {
        Write-SetupLog -Message "Checking internet connectivity..." -Level INFO
        $onlineAvailable = Test-InternetConnection -TimeoutSeconds 4
        if ($onlineAvailable) {
            $googleReachable = Test-GoogleReachable -TimeoutSeconds 4
            if (-not $googleReachable) {
                Write-SetupLog -Message "Google servers (storage.googleapis.com) appear blocked or unreachable without VPN. Local packages will be used automatically." -Level WARN
            }
        }
        Write-SetupLog -Message ("Internet available: " + $onlineAvailable + " | Google reachable: " + $googleReachable) -Level INFO
    }

    $ctx = [PSCustomObject]@{
        ScriptPath           = $packagesRoot
        EnginePath           = $scriptRoot
        Mode                 = $Mode
        ArchiveStrategy      = $ArchiveStrategy
        PathScope            = $PathScope
        Paths                = $paths
        ElevationType        = $elevationType
        OnlineAvailable      = $onlineAvailable
        GoogleReachable      = $googleReachable
        Offline              = $Offline.IsPresent
        Force                = $Force.IsPresent
        Update               = $Update.IsPresent
        DryRun               = $DryRun.IsPresent
        NonInteractive       = $NonInteractive.IsPresent
        PromptTimeoutSeconds = $PromptTimeoutSeconds
        FlutterUpgrading     = $false
    }

    Write-SetupLog -Message "Mode=$Mode | Strategy=$ArchiveStrategy | Scope=$PathScope | Elevation=$elevationType" -Level INFO
    Write-SetupLog -Message "FlutterRoot=$($paths.FlutterRoot) | SdkRoot=$($paths.AndroidSdkRoot)" -Level INFO

    # 4. Inspect all 9 components
    $components = @(Get-AllSetupComponents)
    $skipSet = @($Skip | ForEach-Object { $_ -split ',' } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim().ToLowerInvariant() })
    $plan = New-Object System.Collections.Generic.List[PSCustomObject]

    foreach ($comp in $components) {
        if ($skipSet -contains $comp.Name.ToLowerInvariant()) {
            if ($comp.Name -eq "Flutter" -and $action -in @("Update", "Reinstall")) {
            $ctx.FlutterUpgrading = $true
        }

        $plan.Add([PSCustomObject]@{
                Component  = $comp
                TestResult = [PSCustomObject]@{ State = "Skipped"; Version = $null; Path = $null; Detail = "Skipped via -Skip" }
                Source     = $null
                Action     = "Skip"
                Note       = "Skipped via -Skip"
            })
            continue
        }

        $testRes = & $comp.Test $ctx
        $source = $null
        $action = "Skip"
        $note = $testRes.Detail

        # When Flutter itself is being upgraded/reinstalled in Offline mode, also synchronize
        # AndroidSdk, Gradle, and PubCache from the local kit so old pre-existing caches never mismatch!
        $syncWithFlutter = $ctx.FlutterUpgrading -and ($Mode -eq "Offline") -and ($comp.Name -in @("AndroidSdk", "Gradle", "PubCache"))

        if ($testRes.State -eq "Healthy" -and -not $Force -and -not $syncWithFlutter) {
            # Check if a newer version is available (when online or -Update)
            $source = & $comp.Resolve $ctx
            $availableVer = if ($source -and $source.OnlineVersion) { $source.OnlineVersion } elseif ($source -and $source.LocalVersion) { $source.LocalVersion } else { $null }
            $hasNewer = ($testRes.Version -and $availableVer -and ((Compare-SemanticVersion -Left $testRes.Version -Right $availableVer) -lt 0))

            if ($hasNewer) {
                if ($Update) {
                    $action = "Update"
                    $note = "Update $($testRes.Version) -> $availableVer"
                    if ($source.OnlineVersion -and $source.DownloadUrl -and ($source.OnlineVersion -eq $availableVer)) {
                        $source.SourceType = "Download"
                    }
                } elseif (-not $DryRun) {
                    $ans = Read-TimedChoice -Prompt "$($comp.DisplayName) is installed ($($testRes.Version)), newer version $availableVer available. [K]eep or [U]pdate?" `
                        -ValidChoices @("K", "U") -DefaultChoice "K" -TimeoutSeconds $PromptTimeoutSeconds -NonInteractive:$NonInteractive
                    if ($ans -eq "U") {
                        $action = "Update"
                        $note = "Update $($testRes.Version) -> $availableVer"
                        if ($source.OnlineVersion -and $source.DownloadUrl -and ($source.OnlineVersion -eq $availableVer)) {
                            $source.SourceType = "Download"
                        }
                    } else {
                        $action = "Skip"
                        $note = "Kept installed ($($testRes.Version))"
                    }
                } else {
                    $action = "Skip"
                    $note = "Healthy ($($testRes.Version)); newer $availableVer available"
                }
            } else {
                $action = "Skip"
                $note = "Healthy ($($testRes.Detail))"
            }
        } else {
            $source = & $comp.Resolve $ctx
            if ($source.SourceType -eq "Unavailable") {
                $action = "Unavailable"
                $note = $source.Reason
            } else {
                # If local archive is older than online latest, ask with 10s timeout (default: Local)
                if ($source.SourceType -eq "Local" -and $source.UpdateAvailable) {
                    if ($Update) {
                        $source.SourceType = "Download"
                        $note = "Download latest $($source.OnlineVersion) (local was $($source.LocalVersion))"
                    } elseif (-not $DryRun) {
                        $ans = Read-TimedChoice -Prompt "$($comp.DisplayName): local is $($source.LocalVersion), online latest is $($source.OnlineVersion). Use [L]ocal or [D]ownload latest?" `
                            -ValidChoices @("L", "D") -DefaultChoice "L" -TimeoutSeconds $PromptTimeoutSeconds -NonInteractive:$NonInteractive
                        if ($ans -eq "D") {
                            $source.SourceType = "Download"
                            $note = "Download latest $($source.OnlineVersion)"
                        } else {
                            $note = "Local ($($source.LocalFileName))"
                        }
                    } else {
                        $note = "Local ($($source.LocalFileName)); newer $($source.OnlineVersion) online"
                    }
                } else {
                    $note = if ($source.SourceType -eq "Local") { "Local ($($source.LocalFileName))" } elseif ($source.SourceType -eq "Download") { "Download ($($source.OnlineFileName))" } else { "Action" }
                }
                $action = if ($testRes.State -eq "Healthy") { "Reinstall" } else { "Install" }
            }
        }

        if ($comp.Name -eq "Flutter" -and $action -in @("Update", "Reinstall")) {
            $ctx.FlutterUpgrading = $true
        }

        $plan.Add([PSCustomObject]@{
            Component  = $comp
            TestResult = $testRes
            Source     = $source
            Action     = $action
            Note       = $note
        })
    }

    # 5. Display Plan Table
    Write-SetupLog -Message "Installation Plan:" -Level STEP
    foreach ($item in $plan) {
        $line = ("  {0,-15} | {1,-11} | {2}" -f $item.Component.Name, $item.Action, $item.Note)
        Write-SetupLog -Message $line -Level INFO
    }

    if ($DryRun) {
        Write-SetupLog -Message "[DRY-RUN] Plan displayed above. No changes were made." -Level OK
        exit 0
    }

    # 6. Smart UAC (Section 5.1)
    $plannedActive = @($plan | Where-Object { $_.Action -in @("Install", "Update", "Reinstall") })
    $needsWinRarInstall = $false
    $needsArchiveExtraction = $false
    foreach ($p in $plannedActive) {
        if ($p.Source -and $p.Source.SourceType -in @("Local", "Download")) {
            $fname = if ($p.Source.SourceType -eq "Local") { $p.Source.LocalPath } else { $p.Source.OnlineFileName }
            $ext = if ($fname) { Get-ArchiveExtension -ArchivePath $fname } else { "" }
            if ($ext -in @(".zip", ".rar", ".7z", ".tar.gz")) {
                $needsArchiveExtraction = $true
            }
        }
    }
    if ($needsArchiveExtraction -and -not (Get-WinRARExecutable) -and -not (Get-SevenZipExecutable)) {
        $needsWinRarInstall = $true
    }

    $needsElevation = ($PathScope -eq "Machine") -or $needsWinRarInstall -or
        (@($plannedActive | Where-Object { $_.Source -and $_.Source.NeedsElevation }).Count -gt 0)

    if ($needsElevation -and $elevationType -eq "Limited") {
        Write-SetupLog -Message "Split-token Administrator detected and elevation is needed. Requesting UAC once upfront..." -Level STEP
        $elevRes = Invoke-SelfElevateOnce -ScriptFile $MyInvocation.MyCommand.Path -BasePath $scriptRoot -BoundParams $PSBoundParameters
        if ($elevRes.Launched) {
            exit $elevRes.ExitCode
        }
        Write-SetupLog -Message "UAC declined; continuing in user-space where possible." -Level WARN
    }

    # Prevent UnauthorizedAccessException on HKLM if Machine scope requested without Full Admin token
    if ($ctx.PathScope -eq "Machine" -and $elevationType -ne "Full") {
        Write-SetupLog -Message "Machine PATH scope requires Administrator rights - falling back safely to User scope." -Level WARN
        $ctx.PathScope = "User"
        $PathScope = "User"
    }

    # 7. Locking processes check (upfront before Stage 2)
    if ($plannedActive.Count -gt 0) {
        $locking = @(Get-LockingProcesses)
        if ($locking.Count -gt 0) {
            $procSummary = ($locking | ForEach-Object { "$($_.Name)($($_.Count))" }) -join ", "
            Write-SetupLog -Message "Processes that may lock files: $procSummary" -Level WARN
            $stopAns = Read-TimedChoice -Prompt "Stop background adb/gradle/dart services before installing? [Y]es / [N]o" `
                -ValidChoices @("Y", "N") -DefaultChoice "Y" -TimeoutSeconds $PromptTimeoutSeconds -NonInteractive:$NonInteractive
            if ($stopAns -eq "Y") {
                Stop-LockingServices
                Write-SetupLog -Message "Background locking services stopped." -Level OK
            }
        }
    }

    # ================================================================
    # STAGE 2: UNATTENDED EXECUTION
    # ================================================================
    Write-SetupLog -Message "=== Stage 2/2: Unattended Execution ===" -Level STEP

    if ($needsArchiveExtraction) {
        $extractor = Ensure-ExtractorReady -Ctx $ctx -SampleExtension ".rar"
        if (-not $extractor) {
            Write-SetupLog -Message "No archive extraction tool available (WinRAR, 7-Zip, or UnRAR). Please install WinRAR or place winrar*.exe next to setup.ps1." -Level FAIL
            throw "No extraction tool available."
        }
    }

    # Per-drive disk space check for ALL distinct target drives (handles custom FlutterRoot / AndroidSdkRoot on D:\ etc.)
    if ($plannedActive.Count -gt 0) {
        $driveReqs = @{}
        foreach ($p in $plannedActive) {
            $targetPath = switch ($p.Component.Name) {
                "AndroidSdk" { $paths.AndroidSdkRoot }
                "Gradle"     { $paths.GradleParent }
                "PubCache"   { $paths.PubCacheDir }
                default      { $paths.FlutterRoot }
            }
            $qual = try { (Split-Path -Path $targetPath -Qualifier).TrimEnd(':').ToUpperInvariant() } catch { "C" }
            if ([string]::IsNullOrWhiteSpace($qual)) { $qual = "C" }
            $req = if ($p.Source -and $p.Source.LocalPath -and (Test-Path $p.Source.LocalPath)) {
                Get-RequiredDiskSpaceGB -ArchiveBytes (Get-Item $p.Source.LocalPath).Length -MinimumGB 1
            } else { 2 }
            if (-not $driveReqs.ContainsKey($qual)) { $driveReqs[$qual] = @{ Path = $targetPath; GB = 1 } }
            $driveReqs[$qual].GB += $req
        }
        foreach ($drv in $driveReqs.Keys) {
            $diskRes = Test-DriveDiskSpace -TargetPath $driveReqs[$drv].Path -RequiredGB $driveReqs[$drv].GB
            if (-not $diskRes.Ok) {
                Write-SetupLog -Message "Insufficient disk space on $($diskRes.Drive): ($($diskRes.FreeGB) GB free, ~$($diskRes.RequiredGB) GB required)." -Level FAIL
                throw "Insufficient disk space on drive $($diskRes.Drive):."
            }
            Write-SetupLog -Message "Disk space OK on $($diskRes.Drive): ($($diskRes.FreeGB) GB free, ~$($diskRes.RequiredGB) GB required)." -Level OK
        }
    }

    # For standard (non-admin) users, run UAC-only installers (AndroidStudio .exe) first while user/admin is present
    $execQueue = New-Object System.Collections.Generic.List[PSCustomObject]
    if ($elevationType -eq "Default") {
        foreach ($item in $plan) {
            if ($item.Action -in @("Install", "Update", "Reinstall") -and $item.Source -and $item.Source.NeedsElevation) {
                $execQueue.Add($item)
            }
        }
        foreach ($item in $plan) {
            if (-not $execQueue.Contains($item)) {
                $execQueue.Add($item)
            }
        }
    } else {
        foreach ($item in $plan) { $execQueue.Add($item) }
    }

    $results = New-Object System.Collections.Generic.List[PSCustomObject]
    $statusByName = @{}

    foreach ($item in $execQueue) {
        $comp = $item.Component

        if ($item.Action -eq "Skip") {
            Write-SetupLog -Message "$($comp.DisplayName): SKIP ($($item.Note))" -Level SKIP
            if ($item.TestResult.State -eq "Skipped") {
                $statusByName[$comp.Name] = "SkippedByUser"
                $results.Add([PSCustomObject]@{ Name = $comp.Name; Status = "Skipped (User)"; Source = "-"; Path = "-" })
            } else {
                # Ensure environment variables / PATH (e.g. ANDROID_HOME) are still configured even for pre-existing Healthy tools
                if ($item.TestResult.Path) {
                    & $comp.ApplyEnv $ctx $item.TestResult.Path
                }
                $statusByName[$comp.Name] = "Healthy"
                $results.Add([PSCustomObject]@{ Name = $comp.Name; Status = "Skipped (Healthy)"; Source = "Existing"; Path = $item.TestResult.Path })
            }
            continue
        }

        if ($item.Action -eq "Unavailable") {
            $lvl = if ($comp.Required) { "FAIL" } else { "WARN" }
            Write-SetupLog -Message "$($comp.DisplayName): Unavailable - $($item.Note)" -Level $lvl
            $statusByName[$comp.Name] = "Failed"
            $results.Add([PSCustomObject]@{ Name = $comp.Name; Status = "Unavailable"; Source = "-"; Path = $item.Note })
            if ($comp.Required) {
                throw "Required component '$($comp.Name)' is unavailable: $($item.Note)"
            }
            continue
        }

        # Check DependsOn (skip if dependency failed OR was explicitly skipped by user while not installed)
        $depBlocked = $null
        foreach ($dep in $comp.DependsOn) {
            if ($statusByName.ContainsKey($dep) -and $statusByName[$dep] -in @("Failed", "SkippedByUser")) {
                $depBlocked = $dep
                break
            }
        }
        if ($depBlocked) {
            Write-SetupLog -Message "$($comp.DisplayName): Skipped because dependency '$depBlocked' was not installed." -Level WARN
            $statusByName[$comp.Name] = "Failed"
            $results.Add([PSCustomObject]@{ Name = $comp.Name; Status = "Skipped (Dep Missing)"; Source = "-"; Path = "Needs $depBlocked" })
            continue
        }

        Write-SetupLog -Message "Installing $($comp.DisplayName) ($($item.Note))..." -Level STEP
        $instRes = & $comp.Install $ctx $item.Source

        if ($instRes.Success) {
            & $comp.ApplyEnv $ctx $instRes.Path
            $verRes = & $comp.Verify $ctx
            if ($verRes.Success) {
                Write-SetupLog -Message "$($comp.DisplayName) verified successfully." -Level OK
                $statusByName[$comp.Name] = "Installed"
                $results.Add([PSCustomObject]@{ Name = $comp.Name; Status = "Installed"; Source = $item.Source.SourceType; Path = $verRes.Path })
            } else {
                $lvl = if ($comp.Required) { "FAIL" } else { "WARN" }
                Write-SetupLog -Message "$($comp.DisplayName) installed but verification failed." -Level $lvl
                $statusByName[$comp.Name] = "Failed"
                $results.Add([PSCustomObject]@{ Name = $comp.Name; Status = "Verify Failed"; Source = $item.Source.SourceType; Path = $instRes.Path })
                if ($comp.Required) {
                    Invoke-SetupRollback
                    throw "Required component '$($comp.Name)' failed verification."
                }
            }
        } else {
            $lvl = if ($comp.Required) { "FAIL" } else { "WARN" }
            Write-SetupLog -Message "$($comp.DisplayName) failed: $($instRes.Error)" -Level $lvl
            $statusByName[$comp.Name] = "Failed"
            $results.Add([PSCustomObject]@{ Name = $comp.Name; Status = "Failed"; Source = $item.Source.SourceType; Path = $instRes.Error })
            if ($comp.Required) {
                Invoke-SetupRollback
                throw "Required component '$($comp.Name)' failed: $($instRes.Error)"
            }
        }
    }

    # Notify Windows of environment changes
    Send-EnvironmentChangeBroadcast

    # Summary Table
    Write-SetupLog -Message "========== Setup Summary ==========" -Level STEP
    foreach ($r in $results) {
        Write-SetupLog -Message ("  {0,-15} | {1,-20} | {2,-10} | {3}" -f $r.Name, $r.Status, $r.Source, $r.Path) -Level INFO
    }
    Write-SetupLog -Message "Log saved to: $logPath" -Level INFO

    # Final flutter doctor check (informational)
    $flutterBat = Join-Path $paths.FlutterRoot "flutter\bin\flutter.bat"
    if (Test-Path $flutterBat) {
        Write-SetupLog -Message "Running 'flutter doctor'..." -Level STEP
        $doc = Invoke-BatchCommand -BatchPath $flutterBat -ArgumentList @("doctor", "--suppress-analytics") -TimeoutSeconds 90
        if ($doc.StdOut) {
            Write-Host $doc.StdOut
            Add-Content -Path $logPath -Value $doc.StdOut -Encoding UTF8 -ErrorAction SilentlyContinue
            if ($doc.StdOut -match '\[[X!]\]\s+Network resources') {
                Write-SetupLog -Message "Note: 'Network resources' warning in flutter doctor is completely normal without internet or VPN and does NOT affect offline APK builds." -Level INFO
            }
        }
    }

    Write-SetupLog -Message "Setup finished. Open a new terminal to use updated PATH variables." -Level OK
} catch {
    Write-SetupLog -Message "Fatal error: $($_.Exception.Message)" -Level FAIL
    Write-SetupLog -Message "Log saved to: $logPath" -Level WARN
    if (-not $NonInteractive) {
        Read-Host "Press Enter to exit" | Out-Null
    }
    exit 1
} finally {
    Add-Content -Path $logPath -Value "========== Flutter Setup finished $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ==========" -Encoding UTF8 -ErrorAction SilentlyContinue
}

if (-not $NonInteractive -and -not $DryRun) {
    Read-Host "Press Enter to exit" | Out-Null
}
exit 0
