#Requires -Version 5.1
<#
.SYNOPSIS
    Offline Kit Synchronizer / Builder for Universal Flutter Installer.

.DESCRIPTION
    Updates the local offline installer folder so that ALL archives stay synchronized
    for 100% offline installation and first-time APK builds:
      1. Downloads latest Flutter SDK (with SHA256), MinGit, VS Code User Setup, and WinRAR.
      2. Warms Gradle & Android SDK caches by building a temporary Flutter Android APK.
      3. Atomically repacks Android.rar and .gradle.rar with WinRAR (excluding temp/lock files).
      4. Optionally removes superseded older archives after new ones are verified.
#>
[CmdletBinding()]
param(
    [switch]$SkipDownloads,
    [switch]$SkipWarmup,
    [switch]$SkipRepack,
    [switch]$KeepOldArchives,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$engineRoot = $PSScriptRoot

foreach ($libFile in @("Common.ps1", "EnvVars.ps1", "Archive.ps1", "Download.ps1", "Sources.ps1", "Preflight.ps1", "KitBuilder.ps1")) {
    . (Join-Path $engineRoot "lib\$libFile")
}
. (Join-Path $engineRoot "components\AndroidSdk.ps1")
. (Join-Path $engineRoot "components\AndroidStudio.ps1")

$scriptRoot = Resolve-PackagesDirectory -EngineRoot $engineRoot

$logPath = Initialize-SetupLog

try {
    Write-SetupLog -Message "=== Offline Kit Synchronizer (build-kit.ps1) ===" -Level STEP

    if (-not (Test-InternetConnection -TimeoutSeconds 5)) {
        Write-SetupLog -Message "Internet connection is required to synchronize the offline kit." -Level FAIL
        throw "No internet connection."
    }
    if (-not $SkipDownloads -and -not (Test-GoogleReachable -TimeoutSeconds 4)) {
        Write-SetupLog -Message "Google servers (storage.googleapis.com) appear unreachable without VPN; Flutter online download check may fall back to local files." -Level WARN
    }

    # 1. Check & download latest packages
    $targets = @(
        @{ Name = "Flutter"; Patterns = @("flutter*.zip", "flutter*.rar", "flutter*.7z", "flutter*.tar.gz") },
        @{ Name = "Git";     Patterns = @("MinGit*.zip") },
        @{ Name = "VSCode";  Patterns = @("VSCodeUserSetup*.exe") },
        @{ Name = "WinRAR";  Patterns = @("winrar*.exe", "wrar*.exe") }
    )

    if (-not $SkipDownloads) {
        foreach ($t in $targets) {
            $res = Resolve-ComponentSource -ComponentName $t.Name -BasePath $scriptRoot -LocalPatterns $t.Patterns -Strategy "Latest" -OnlineAvailable $true
            $needsDl = ($res.SourceType -eq "Download") -or ($res.SourceType -eq "Local" -and $res.UpdateAvailable)
            if ($needsDl -and $res.DownloadUrl) {
                $localLabel = if ($res.LocalVersion) { $res.LocalVersion } else { "none" }
                $onlineLabel = if ($res.OnlineVersion) { $res.OnlineVersion } else { "latest" }
                Write-SetupLog -Message "$($t.Name): updating $localLabel -> $onlineLabel ($($res.OnlineFileName))" -Level STEP
                if (-not $DryRun) {
                    $dl = Invoke-FileDownload -Url $res.DownloadUrl -FileName $res.OnlineFileName -CacheDirectory $scriptRoot -ExpectedSha256 $res.Sha256
                    if ($dl.Success) {
                        if (-not $KeepOldArchives) {
                            $removed = @(Remove-SupersededPackages -Directory $scriptRoot -Patterns $t.Patterns -KeepFilePath $dl.FilePath)
                            foreach ($rm in $removed) {
                                Write-SetupLog -Message "Removed superseded archive: $([System.IO.Path]::GetFileName($rm))" -Level INFO
                            }
                        }
                    } else {
                        Write-SetupLog -Message "Failed to download $($t.Name): $($dl.Error)" -Level WARN
                    }
                }
            } else {
                Write-SetupLog -Message "$($t.Name): already up to date ($($res.LocalFileName))." -Level OK
            }
        }
    }

    # 2. Warm Gradle & Android SDK cache using installed Flutter
    $paths = Get-SafeInstallPaths
    $flutterBat = Join-Path $paths.FlutterRoot "flutter\bin\flutter.bat"
    if (-not $SkipWarmup) {
        if ($DryRun) {
            Write-SetupLog -Message "[DRY-RUN] Would warm Gradle/SDK cache using: $flutterBat" -Level INFO
        } else {
            $warm = Invoke-FlutterCacheWarmup -FlutterBatPath $flutterBat
            if (-not $warm.Success) {
                Write-SetupLog -Message "Warmup warning: $($warm.Error)" -Level WARN
            }
        }
    }

    # 3. Repack synchronized Android.rar and .gradle.rar
    if (-not $SkipRepack) {
        Stop-LockingServices
        $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $paths.AndroidSdkRoot
        $gradleDir = if ($paths.GradleUserHome) { $paths.GradleUserHome } else { Join-Path $paths.GradleParent ".gradle" }

        if ($DryRun) {
            Write-SetupLog -Message "[DRY-RUN] Would repack Android.rar from $sdkRoot and .gradle.rar from $gradleDir" -Level INFO
        } else {
            if ($sdkRoot) {
                $sdkPack = Invoke-WinRARRepackAtomic -SourcePath $sdkRoot -DestinationArchive (Join-Path $scriptRoot "Android.rar") -Exclusions (Get-ArchiveRepackExclusions -Target "AndroidSdk")
                if (-not $sdkPack.Success) { Write-SetupLog -Message "Android.rar repack failed: $($sdkPack.Error)" -Level WARN }
            }
            if (Test-Path $flutterBat) {
                $grPack = New-MinimalGradleCacheArchive -FlutterBatPath $flutterBat -DestinationArchive (Join-Path $scriptRoot ".gradle.rar") -IncludeRelease
                if (-not $grPack.Success) { Write-SetupLog -Message "Minimal .gradle.rar build failed: $($grPack.Error)" -Level WARN }

                $pubPack = New-MinimalPubCacheArchive -FlutterBatPath $flutterBat -DestinationArchive (Join-Path $scriptRoot "pub-cache.rar")
                if (-not $pubPack.Success) { Write-SetupLog -Message "pub-cache.rar pack failed: $($pubPack.Error)" -Level WARN }
            }
            $asDir = Find-AndroidStudioInstall
            if ($asDir) {
                $asPluginsDir = Get-AndroidStudioPluginsDir -StudioDir $asDir
                if ($asPluginsDir) {
                    $asPlugPack = New-AndroidStudioPluginsArchive -PluginsSourceDir $asPluginsDir -DestinationArchive (Join-Path $scriptRoot "android-studio-plugins.rar")
                    if (-not $asPlugPack.Success) { Write-SetupLog -Message "android-studio-plugins.rar pack warning: $($asPlugPack.Error)" -Level WARN }
                }
            }
        }
    }

    Write-SetupLog -Message "Offline kit synchronization completed. Log: $logPath" -Level OK
} catch {
    Write-SetupLog -Message "Kit sync failed: $($_.Exception.Message)" -Level FAIL
    exit 1
}
