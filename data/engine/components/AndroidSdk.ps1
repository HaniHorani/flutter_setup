#Requires -Version 5.1
<#
.SYNOPSIS
    Android SDK component.
    Accurately detects true SDK root by locating platform-tools\adb.exe (handles nested Sdk\ folders).
#>

function Find-AndroidSdkRoot {
    param([Parameter(Mandatory = $true)][string]$BaseSdkPath)
    if (-not (Test-Path $BaseSdkPath)) { return $null }

    $candidates = @(
        $BaseSdkPath,
        (Join-Path $BaseSdkPath "Sdk"),
        (Join-Path $BaseSdkPath "sdk"),
        (Join-Path $BaseSdkPath "Android\Sdk"),
        (Join-Path $BaseSdkPath "android-sdk")
    ) | Select-Object -Unique

    foreach ($c in $candidates) {
        if (Test-Path (Join-Path $c "platform-tools\adb.exe")) {
            return $c
        }
    }
    return $null
}

function Get-HighestInstalledAndroidApi {
    param([Parameter(Mandatory = $true)][string]$SdkRoot)
    $platDir = Join-Path $SdkRoot "platforms"
    if (-not (Test-Path $platDir)) { return 0 }
    $highest = 0
    foreach ($d in (Get-ChildItem -Path $platDir -Directory -ErrorAction SilentlyContinue)) {
        if ($d.Name -match '^android-(\d+)') {
            $num = [int]$Matches[1]
            if ($num -gt $highest) { $highest = $num }
        }
    }
    return $highest
}

function Get-ExpectedAndroidSdkReqsForFlutter {
    param([string]$FlutterRoot)
    if ([string]::IsNullOrWhiteSpace($FlutterRoot)) { return $null }
    $extKt = Join-Path $FlutterRoot "flutter\packages\flutter_tools\gradle\src\main\kotlin\FlutterExtension.kt"
    if (-not (Test-Path $extKt)) { return $null }
    try {
        $txt = Get-Content -Path $extKt -Raw -ErrorAction Stop
        $api = 0
        $ndk = $null
        if ($txt -match 'compileSdkVersion[^=]*=\s*(\d+)') { $api = [int]$Matches[1] }
        if ($txt -match 'ndkVersion[^=]*=\s*"([^"]+)"') { $ndk = $Matches[1] }
        if ($api -gt 0 -or $ndk) {
            return [PSCustomObject]@{ CompileSdk = $api; NdkVersion = $ndk }
        }
    } catch { }
    return $null
}

function Find-JavaHomeForAndroid {
    if ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME "bin\java.exe"))) {
        return $env:JAVA_HOME
    }
    $jbrCandidates = @(
        "$env:ProgramFiles\Android\Android Studio\jbr",
        "$env:LOCALAPPDATA\Programs\Android Studio\jbr",
        "$env:ProgramFiles\Android\Android Studio\jre"
    )
    foreach ($j in $jbrCandidates) {
        if (Test-Path (Join-Path $j "bin\java.exe")) { return $j }
    }
    $javaCmd = Get-Command -Name "java.exe" -ErrorAction SilentlyContinue
    if ($javaCmd -and $javaCmd.Source) {
        return (Split-Path -Parent (Split-Path -Parent $javaCmd.Source))
    }
    return $null
}

function New-AndroidSdkComponent {
    return [PSCustomObject]@{
        Name        = "AndroidSdk"
        DisplayName = "Android SDK"
        Required    = $false
        DependsOn   = @()
        Test        = {
            param($Ctx)
            $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot
            if (-not $sdkRoot) {
                return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $Ctx.Paths.AndroidSdkRoot; Detail = "platform-tools\adb.exe not found" }
            }
            $platforms = @(Get-ChildItem -Path (Join-Path $sdkRoot "platforms") -Directory -ErrorAction SilentlyContinue)
            if ($platforms.Count -eq 0) {
                return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $sdkRoot; Detail = "platform-tools found at $sdkRoot but no Android platforms installed" }
            }
            # Detect outdated pre-existing Android SDKs (missing required API level, cmdline-tools, build-tools, or NDK)
            $flReqs = if ($Ctx.Paths -and $Ctx.Paths.FlutterRoot) { Get-ExpectedAndroidSdkReqsForFlutter -FlutterRoot $Ctx.Paths.FlutterRoot } else { $null }
            if ($flReqs) {
                $highestApi = Get-HighestInstalledAndroidApi -SdkRoot $sdkRoot
                if ($flReqs.CompileSdk -gt 0 -and $highestApi -lt $flReqs.CompileSdk) {
                    return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $sdkRoot; Detail = "Old Android SDK (highest API $highestApi; Flutter requires android-$($flReqs.CompileSdk))" }
                }
                if (-not (Test-Path (Join-Path $sdkRoot "cmdline-tools\latest\bin\sdkmanager.bat"))) {
                    return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $sdkRoot; Detail = "Old Android SDK missing cmdline-tools\latest" }
                }
                if (@(Get-ChildItem -Path (Join-Path $sdkRoot "build-tools") -Directory -ErrorAction SilentlyContinue).Count -eq 0) {
                    return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $sdkRoot; Detail = "Old Android SDK missing build-tools" }
                }
                if ($Ctx.Mode -eq "Offline" -and $flReqs.NdkVersion -and -not (Test-Path (Join-Path $sdkRoot "ndk\$($flReqs.NdkVersion)"))) {
                    return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $sdkRoot; Detail = "Old Android SDK missing required NDK $($flReqs.NdkVersion)" }
                }
            }
            $detail = "SDK at $sdkRoot ($($platforms.Count) platforms)"
            return [PSCustomObject]@{ State = "Healthy"; Version = $null; Path = $sdkRoot; Detail = $detail }
        }
        Resolve     = {
            param($Ctx)
            if ($Ctx.Mode -eq "Official") {
                return [PSCustomObject]@{
                    SourceType = "Unavailable"; LocalPath = $null; DownloadUrl = $null; UpdateAvailable = $false;
                    NeedsElevation = $false; Reason = "Official mode: Android SDK is managed via Android Studio SDK Manager."
                }
            }
            $src = Resolve-ComponentSource -ComponentName "AndroidSdk" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @("android*.rar", "android*.zip", "android*.7z", "android*.tar.gz", "sdk*.rar", "sdk*.zip", "sdk*.7z", "sdk*.tar.gz") `
                -ExcludePatterns @("android-studio*") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $Ctx.OnlineAvailable -Offline:$Ctx.Offline
            $src | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue $false -Force
            return $src
        }
        Install     = {
            param($Ctx, $Source)
            $dest = $Ctx.Paths.AndroidSdkRoot
            Ensure-TrackedDirectory -Path $dest | Out-Null

            if ($Source.SourceType -eq "Local") {
                $ext = Get-ArchiveExtension -ArchivePath $Source.LocalPath
                $extractor = Find-ExtractorTool -ArchiveExtension $ext
                if (-not $extractor) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No extractor available for $($Source.LocalPath)" }
                }
                # When upgrading an existing older Android SDK (without -Force), merge non-destructively
                # into the existing SDK root so pre-existing older platforms/emulators stay safe while
                # modern platforms/build-tools/cmdline-tools/NDK are updated cleanly!
                # When -Force is checked (or on a clean PC), replace cleanly via atomic staging.
                $existingRoot = Find-AndroidSdkRoot -BaseSdkPath $dest
                if ($existingRoot -and -not $Ctx.Force) {
                    Write-SetupLog -Message "Upgrading existing Android SDK in-place (preserving older platforms): $existingRoot" -Level INFO
                    $exRes = Expand-ArchiveAtomic -ArchivePath $Source.LocalPath -DestinationPath $existingRoot -Extractor $extractor -ExpectedMarkerRelativePath "platform-tools\adb.exe" -MergeIntoDestination
                } else {
                    $exRes = Expand-ArchiveAtomic -ArchivePath $Source.LocalPath -DestinationPath $dest -Extractor $extractor -ExpectedMarkerRelativePath "platform-tools\adb.exe" -ReplaceTarget
                }
                if (-not $exRes.Success) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = $exRes.Error }
                }
                $trueRoot = Find-AndroidSdkRoot -BaseSdkPath $dest
                return [PSCustomObject]@{ Success = ($null -ne $trueRoot); Path = $trueRoot; Error = "" }
            }

            if ($Source.SourceType -eq "Download") {
                $javaHome = Find-JavaHomeForAndroid
                if (-not $javaHome) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "Online SDK install requires Java (Android Studio JBR not found)." }
                }
                $dl = Invoke-FileDownload -Url $Source.DownloadUrl -FileName $Source.OnlineFileName -CacheDirectory $Ctx.ScriptPath -ExpectedSha256 $Source.Sha256
                if (-not $dl.Success) { return [PSCustomObject]@{ Success = $false; Path = $null; Error = $dl.Error } }

                $ext = Get-ArchiveExtension -ArchivePath $dl.FilePath
                $extractor = Find-ExtractorTool -ArchiveExtension $ext
                if (-not $extractor) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No extractor available for $($dl.FilePath)" }
                }

                $cmdToolsLatest = Join-Path $dest "cmdline-tools\latest"
                $tmpExtract = Join-Path $dest "cmdline-tools\.tmp_extract"
                $exRes = Expand-ArchiveAtomic -ArchivePath $dl.FilePath -DestinationPath $tmpExtract -Extractor $extractor -ExpectedMarkerRelativePath "bin\sdkmanager.bat" -ReplaceTarget
                if (-not $exRes.Success) { return [PSCustomObject]@{ Success = $false; Path = $null; Error = $exRes.Error } }

                $inner = if (Test-Path (Join-Path $tmpExtract "cmdline-tools\bin\sdkmanager.bat")) {
                    Join-Path $tmpExtract "cmdline-tools"
                } else {
                    $tmpExtract
                }
                if (Test-Path $cmdToolsLatest) { Remove-Item -Path $cmdToolsLatest -Recurse -Force -ErrorAction SilentlyContinue }
                Move-Item -Path $inner -Destination $cmdToolsLatest -Force
                if (Test-Path $tmpExtract) { Remove-Item -Path $tmpExtract -Recurse -Force -ErrorAction SilentlyContinue }

                $env:JAVA_HOME = $javaHome
                $sdkMgr = Join-Path $cmdToolsLatest "bin\sdkmanager.bat"
                Write-SetupLog -Message "Installing Android platform-tools and latest platform via sdkmanager..." -Level STEP
                $r = Invoke-ExternalProcess -FilePath "cmd.exe" -RawArguments "/s /c `"echo y | `"$sdkMgr`" --sdk_root=`"$dest`" `"platform-tools`" `"platforms;android-35`" `"build-tools;35.0.0`"`"" -TimeoutSeconds 900
                $trueRoot = Find-AndroidSdkRoot -BaseSdkPath $dest
                return [PSCustomObject]@{ Success = ($null -ne $trueRoot); Path = $trueRoot; Error = if ($trueRoot) { "" } else { "sdkmanager failed: $($r.StdErr)" } }
            }

            return [PSCustomObject]@{ Success = $false; Path = $null; Error = $Source.Reason }
        }
        ApplyEnv    = {
            param($Ctx, $InstallPath)
            $sdkRoot = if ($InstallPath) { $InstallPath } else { Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot }
            if (-not $sdkRoot) { return }
            Set-SetupEnvVar -Name "ANDROID_HOME" -Value $sdkRoot -Scope $Ctx.PathScope
            $sdkTools = @(
                (Join-Path $sdkRoot "platform-tools"),
                (Join-Path $sdkRoot "cmdline-tools\latest\bin"),
                (Join-Path $sdkRoot "emulator"),
                (Join-Path $sdkRoot "tools"),
                (Join-Path $sdkRoot "tools\bin")
            )
            Add-RegistryPathEntries -Entries $sdkTools -Scope $Ctx.PathScope -RequireExisting | Out-Null
        }
        Verify      = {
            param($Ctx)
            $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot
            if (-not $sdkRoot) {
                return [PSCustomObject]@{ Success = $false; Version = $null; Path = $null }
            }
            $platforms = @(Get-ChildItem -Path (Join-Path $sdkRoot "platforms") -Directory -ErrorAction SilentlyContinue)
            return [PSCustomObject]@{ Success = ($platforms.Count -gt 0); Version = $null; Path = $sdkRoot }
        }
    }
}
