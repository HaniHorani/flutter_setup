#Requires -Version 5.1
<#
.SYNOPSIS
    Android Studio component (optional).
    Fixes NSIS /D argument (no quotes!) and defaults to C:\Program Files\Android\Android Studio.
    Supports ZIP portable fallback in %LOCALAPPDATA%\Programs\Android Studio when non-admin/UAC declined.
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

function New-AndroidStudioComponent {
    return [PSCustomObject]@{
        Name        = "AndroidStudio"
        DisplayName = "Android Studio"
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
            return [PSCustomObject]@{ State = "Healthy"; Version = $ver; Path = $dir; Detail = "Android Studio $ver".Trim() }
        }
        Resolve     = {
            param($Ctx)
            $src = Resolve-ComponentSource -ComponentName "AndroidStudio" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @("android-studio*.exe", "android-studio*.zip", "android-studio*.rar", "android-studio*.7z") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $false -Offline
            $needsAdmin = ($src.SourceType -eq "Local" -and (Get-ArchiveExtension -ArchivePath $src.LocalPath) -eq ".exe")
            $src | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue $needsAdmin -Force
            return $src
        }
        Install     = {
            param($Ctx, $Source)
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
                    # Try portable ZIP fallback if present
                    $zipCands = @(Get-LocalPackageCandidates -BasePath $Ctx.ScriptPath -Patterns @("android-studio*.zip", "android-studio*.rar", "android-studio*.7z") -Strategy $Ctx.ArchiveStrategy)
                    if ($zipCands.Count -gt 0) {
                        Write-SetupLog -Message "UAC declined; falling back to portable Android Studio archive: $($zipCands[0].Name)" -Level WARN
                        $filePath = $zipCands[0].FullName
                        $ext = Get-ArchiveExtension -ArchivePath $filePath
                    } else {
                        return [PSCustomObject]@{ Success = $false; Path = $null; Error = "UAC declined for Android Studio installer and no portable archive found." }
                    }
                } elseif ($r.ExitCode -eq 0 -or $r.ExitCode -eq 1) {
                    $found = Find-AndroidStudioInstall
                    return [PSCustomObject]@{ Success = ($null -ne $found); Path = $found; Error = "" }
                } else {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "Android Studio installer exited with code $($r.ExitCode)." }
                }
            }

            # Portable archive extraction into %LOCALAPPDATA%\Programs\Android Studio
            $portableDest = Join-Path $env:LOCALAPPDATA "Programs\Android Studio"
            $extractor = Find-ExtractorTool -ArchiveExtension $ext
            if (-not $extractor) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No extractor available for $filePath" }
            }
            $exRes = Expand-ArchiveAtomic -ArchivePath $filePath -DestinationPath $portableDest -Extractor $extractor -ExpectedMarkerRelativePath "bin\studio64.exe" -ReplaceTarget
            if (-not $exRes.Success) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = $exRes.Error }
            }
            return [PSCustomObject]@{ Success = $true; Path = $portableDest; Error = "" }
        }
        ApplyEnv    = { param($Ctx, $InstallPath) }
        Verify      = {
            param($Ctx)
            $dir = Find-AndroidStudioInstall
            return [PSCustomObject]@{ Success = ($null -ne $dir); Version = $null; Path = $dir }
        }
    }
}
