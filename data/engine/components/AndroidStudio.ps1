#Requires -Version 5.1
<#
.SYNOPSIS
    Android Studio + Flutter/Dart plugins component (optional).
    - Fixes NSIS /D argument (no quotes!) and defaults to C:\Program Files\Android\Android Studio.
    - Supports ZIP portable fallback in %LOCALAPPDATA%\Programs\Android Studio when non-admin/UAC declined.
    - Automatically installs Dart & Flutter plugins (offline from android-studio-plugins*.rar/.zip/.7z,
      or online via 'studio64.exe installPlugins Dart io.flutter').
    - If Android Studio is already installed without Flutter/Dart plugins, installs ONLY the plugins!
#>

function Format-AndroidStudioSilentArgs {
    param([Parameter(Mandatory = $true)][string]$InstallDir)
    # NSIS requires /D= to be the LAST parameter and UNQUOTED even when containing spaces
    return "/S /D=$($InstallDir.TrimEnd('\'))"
}

function Find-AndroidStudioInstall {
    $candidates = @(
        "$env:ProgramFiles\Android\Android Studio",
        "$env:LOCALAPPDATA\Programs\Android Studio",
        "$env:ProgramFiles\Android\android-studio"
    )
    foreach ($dir in $candidates) {
        if (Test-Path (Join-Path $dir "bin\studio64.exe")) {
            return $dir
        }
    }
    return $null
}

function Get-AndroidStudioPluginsDir {
    param([Parameter(Mandatory = $true)][string]$StudioDir)
    $piPath = Join-Path $StudioDir "product-info.json"
    if (Test-Path $piPath) {
        try {
            $pi = Get-Content -Path $piPath -Raw | ConvertFrom-Json
            if ($pi -and $pi.dataDirectoryName) {
                return (Join-Path $env:APPDATA "Google\$($pi.dataDirectoryName)\plugins")
            }
        } catch { }
    }
    # Fallback: latest existing AndroidStudio* directory in %APPDATA%\Google
    $googleDir = Join-Path $env:APPDATA "Google"
    if (Test-Path $googleDir) {
        $latest = Get-ChildItem -Path $googleDir -Directory -Filter "AndroidStudio*" -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending | Select-Object -First 1
        if ($latest) {
            return (Join-Path $latest.FullName "plugins")
        }
    }
    return $null
}

function Test-AndroidStudioFlutterPluginsInstalled {
    param([Parameter(Mandatory = $true)][string]$StudioDir)
    $pluginsDir = Get-AndroidStudioPluginsDir -StudioDir $StudioDir
    if (-not $pluginsDir -or -not (Test-Path $pluginsDir)) { return $false }
    $hasDart = Test-Path (Join-Path $pluginsDir "Dart")
    $hasFlutter = (Test-Path (Join-Path $pluginsDir "flutter-intellij")) -or (Test-Path (Join-Path $pluginsDir "flutter"))
    return ($hasDart -and $hasFlutter)
}

function Install-AndroidStudioFlutterPlugins {
    param(
        [Parameter(Mandatory = $true)]$Ctx,
        [Parameter(Mandatory = $true)][string]$StudioDir
    )
    if (Test-AndroidStudioFlutterPluginsInstalled -StudioDir $StudioDir) {
        return $true
    }

    $pluginsDir = Get-AndroidStudioPluginsDir -StudioDir $StudioDir
    $pluginArchives = @(Get-LocalPackageCandidates -BasePath $Ctx.ScriptPath -Patterns @("android-studio-plugins*.rar", "android-studio-plugins*.zip", "android-studio-plugins*.7z") -Strategy $Ctx.ArchiveStrategy)

    if ($pluginsDir -and $pluginArchives.Count -gt 0) {
        $arc = $pluginArchives[0].FullName
        $ext = Get-ArchiveExtension -ArchivePath $arc
        $extractor = Find-ExtractorTool -ArchiveExtension $ext
        if ($extractor) {
            Write-SetupLog -Message "Installing Android Studio Flutter & Dart plugins offline into: $pluginsDir" -Level STEP
            if (-not (Test-Path $pluginsDir)) {
                New-Item -ItemType Directory -Path $pluginsDir -Force | Out-Null
            }
            $exRes = Expand-ArchiveAtomic -ArchivePath $arc -DestinationPath $pluginsDir -Extractor $extractor -ExpectedMarkerRelativePath "Dart" -MergeIntoDestination
            if ($exRes.Success) {
                Write-SetupLog -Message "Android Studio Flutter & Dart plugins installed offline." -Level OK
                return $true
            }
            Write-SetupLog -Message "Offline Android Studio plugin extraction warning: $($exRes.Error)" -Level WARN
        }
    }

    if (-not $Ctx.Offline -and $Ctx.OnlineAvailable) {
        $studioExe = Join-Path $StudioDir "bin\studio64.exe"
        if (Test-Path $studioExe) {
            Write-SetupLog -Message "Installing Android Studio Flutter & Dart plugins online..." -Level STEP
            $r = Invoke-ExternalProcess -FilePath $studioExe -ArgumentList @("installPlugins", "Dart", "io.flutter") -TimeoutSeconds 180
            if ($r.ExitCode -eq 0) { return $true }
        }
    }

    return (Test-AndroidStudioFlutterPluginsInstalled -StudioDir $StudioDir)
}

function New-AndroidStudioComponent {
    return [PSCustomObject]@{
        Name        = "AndroidStudio"
        DisplayName = "Android Studio + Flutter Plugin"
        Required    = $false
        DependsOn   = @()
        Test        = {
            param($Ctx)
            $dir = Find-AndroidStudioInstall
            if (-not $dir) {
                return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $null; Detail = "studio64.exe not found" }
            }
            $ver = $null
            $piPath = Join-Path $dir "product-info.json"
            if (Test-Path $piPath) {
                try {
                    $pi = Get-Content -Path $piPath -Raw | ConvertFrom-Json
                    $ver = $pi.version
                } catch { }
            }
            if (-not (Test-AndroidStudioFlutterPluginsInstalled -StudioDir $dir)) {
                return [PSCustomObject]@{ State = "Broken"; Version = $ver; Path = $dir; Detail = "Android Studio installed, missing Flutter/Dart plugins" }
            }
            return [PSCustomObject]@{ State = "Healthy"; Version = $ver; Path = $dir; Detail = "Android Studio $ver + Flutter/Dart plugins".Trim() }
        }
        Resolve     = {
            param($Ctx)
            $existingDir = Find-AndroidStudioInstall
            if ($existingDir -and -not $Ctx.Force) {
                # Only plugins are needed — no UAC required!
                $pluginArc = @(Get-LocalPackageCandidates -BasePath $Ctx.ScriptPath -Patterns @("android-studio-plugins*.rar", "android-studio-plugins*.zip", "android-studio-plugins*.7z") -Strategy $Ctx.ArchiveStrategy)
                if ($pluginArc.Count -gt 0) {
                    return [PSCustomObject]@{
                        SourceType = "Local"; LocalPath = $pluginArc[0].FullName; LocalFileName = $pluginArc[0].Name;
                        LocalVersion = $null; DownloadUrl = $null; OnlineVersion = $null; UpdateAvailable = $false;
                        NeedsElevation = $false; PluginsOnly = $true; Reason = ""
                    }
                }
                if (-not $Ctx.Offline -and $Ctx.OnlineAvailable) {
                    return [PSCustomObject]@{
                        SourceType = "Action"; LocalPath = $null; LocalFileName = $null;
                        LocalVersion = $null; DownloadUrl = $null; OnlineVersion = $null; UpdateAvailable = $false;
                        NeedsElevation = $false; PluginsOnly = $true; Reason = ""
                    }
                }
            }

            $src = Resolve-ComponentSource -ComponentName "AndroidStudio" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @("android-studio*.exe", "android-studio*.zip", "android-studio*.rar", "android-studio*.7z") `
                -ExcludePatterns @("android-studio-plugins*") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $false -Offline
            $needsAdmin = ($src.SourceType -eq "Local" -and (Get-ArchiveExtension -ArchivePath $src.LocalPath) -eq ".exe")
            $src | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue $needsAdmin -Force
            $src | Add-Member -NotePropertyName "PluginsOnly" -NotePropertyValue $false -Force
            return $src
        }
        Install     = {
            param($Ctx, $Source)
            $studioDir = Find-AndroidStudioInstall
            $needAppInstall = (-not $studioDir) -or $Ctx.Force

            if ($needAppInstall -and -not $Source.PluginsOnly) {
                if ($Source.SourceType -eq "Unavailable") {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No Android Studio installer found. Download from https://developer.android.com/studio" }
                }

                $filePath = $Source.LocalPath
                $ext = Get-ArchiveExtension -ArchivePath $filePath

                if ($ext -eq ".exe") {
                    $installDir = "$env:ProgramFiles\Android\Android Studio"
                    $rawArgs = Format-AndroidStudioSilentArgs -InstallDir $installDir
                    $elevate = ($Ctx.ElevationType -ne "Full")
                    $r = Invoke-ExternalProcess -FilePath $filePath -RawArguments $rawArgs -Elevate:$elevate -Hidden
                    if ($r.UacCancelled) {
                        $zipCands = @(Get-LocalPackageCandidates -BasePath $Ctx.ScriptPath -Patterns @("android-studio*.zip", "android-studio*.rar", "android-studio*.7z") -ExcludePatterns @("android-studio-plugins*") -Strategy $Ctx.ArchiveStrategy)
                        if ($zipCands.Count -gt 0) {
                            Write-SetupLog -Message "UAC declined; falling back to portable Android Studio archive: $($zipCands[0].Name)" -Level WARN
                            $filePath = $zipCands[0].FullName
                            $ext = Get-ArchiveExtension -ArchivePath $filePath
                        } else {
                            return [PSCustomObject]@{ Success = $false; Path = $null; Error = "UAC declined for Android Studio installer and no portable archive found." }
                        }
                    } elseif ($r.ExitCode -eq 0 -or $r.ExitCode -eq 1) {
                        $studioDir = Find-AndroidStudioInstall
                    } else {
                        return [PSCustomObject]@{ Success = $false; Path = $null; Error = "Android Studio installer exited with code $($r.ExitCode)." }
                    }
                }

                if (-not $studioDir -and $ext -ne ".exe") {
                    $portableDest = Join-Path $env:LOCALAPPDATA "Programs\Android Studio"
                    $extractor = Find-ExtractorTool -ArchiveExtension $ext
                    if (-not $extractor) {
                        return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No extractor available for $filePath" }
                    }
                    $exRes = Expand-ArchiveAtomic -ArchivePath $filePath -DestinationPath $portableDest -Extractor $extractor -ExpectedMarkerRelativePath "bin\studio64.exe" -ReplaceTarget
                    if (-not $exRes.Success) {
                        return [PSCustomObject]@{ Success = $false; Path = $null; Error = $exRes.Error }
                    }
                    $studioDir = $portableDest
                }
            }

            if (-not $studioDir) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "Android Studio installation could not be located." }
            }

            # Install Flutter & Dart plugins (offline archive first, then online)
            $plugOk = Install-AndroidStudioFlutterPlugins -Ctx $Ctx -StudioDir $studioDir
            if ($Source.PluginsOnly -and -not $plugOk) {
                return [PSCustomObject]@{ Success = $false; Path = $studioDir; Error = "Failed to install Android Studio Flutter/Dart plugins." }
            }

            return [PSCustomObject]@{ Success = $true; Path = $studioDir; Error = "" }
        }
        ApplyEnv    = { param($Ctx, $InstallPath) }
        Verify      = {
            param($Ctx)
            $dir = Find-AndroidStudioInstall
            return [PSCustomObject]@{ Success = ($null -ne $dir); Version = $null; Path = $dir }
        }
    }
}
