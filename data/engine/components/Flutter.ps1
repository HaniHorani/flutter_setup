#Requires -Version 5.1
<#
.SYNOPSIS
    Flutter SDK component (required).
    Atomic extraction with backup/restore so existing working Flutter is never corrupted.
#>

function Get-InstalledFlutterVersion {
    param([string]$FlutterDir)
    if (-not $FlutterDir) { return $null }
    $verFile = Join-Path $FlutterDir "version"
    if (Test-Path $verFile) {
        $raw = (Get-Content -Path $verFile -ErrorAction SilentlyContinue | Select-Object -First 1)
        $parsed = Get-ParsedVersionFromName -Name $raw
        if ($parsed) { return $parsed }
    }
    $bat = Join-Path $FlutterDir "bin\flutter.bat"
    if (Test-Path $bat) {
        $r = Invoke-ExternalProcess -FilePath "cmd.exe" -ArgumentList @("/c", $bat, "--version", "--suppress-analytics") -TimeoutSeconds 30
        if ($r.ExitCode -eq 0) {
            return Get-ParsedVersionFromName -Name $r.StdOut
        }
    }
    return $null
}

function New-FlutterComponent {
    return [PSCustomObject]@{
        Name        = "Flutter"
        DisplayName = "Flutter SDK"
        Required    = $true
        DependsOn   = @("Git")
        Test        = {
            param($Ctx)
            $flutterDir = Join-Path $Ctx.Paths.FlutterRoot "flutter"
            $bat = Join-Path $flutterDir "bin\flutter.bat"
            if (-not (Test-Path $bat)) {
                return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $flutterDir; Detail = "flutter.bat not found" }
            }
            $ver = Get-InstalledFlutterVersion -FlutterDir $flutterDir
            if (-not $ver) {
                return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $flutterDir; Detail = "Flutter version unreadable" }
            }
            return [PSCustomObject]@{ State = "Healthy"; Version = $ver; Path = $flutterDir; Detail = "Flutter $ver" }
        }
        Resolve     = {
            param($Ctx)
            $src = Resolve-ComponentSource -ComponentName "Flutter" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @("flutter*.zip", "flutter*.rar", "flutter*.7z", "flutter*.tar.gz") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $Ctx.OnlineAvailable -Offline:$Ctx.Offline
            $src | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue $false -Force
            return $src
        }
        Install     = {
            param($Ctx, $Source)
            $filePath = $Source.LocalPath
            if ($Source.SourceType -eq "Download") {
                $dl = Invoke-FileDownload -Url $Source.DownloadUrl -FileName $Source.OnlineFileName -CacheDirectory $Ctx.ScriptPath -ExpectedSha256 $Source.Sha256
                if (-not $dl.Success) { return [PSCustomObject]@{ Success = $false; Path = $null; Error = $dl.Error } }
                $filePath = $dl.FilePath
            }

            $ext = Get-ArchiveExtension -ArchivePath $filePath
            $extractor = Find-ExtractorTool -ArchiveExtension $ext
            if (-not $extractor) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No extractor available for $filePath" }
            }

            Ensure-TrackedDirectory -Path $Ctx.Paths.FlutterRoot | Out-Null
            $flutterDir = Join-Path $Ctx.Paths.FlutterRoot "flutter"

            # Extract into staging and swap flutter\ directory atomically
            $runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
            $stageParent = Join-Path $Ctx.Paths.FlutterRoot (".flutter_stage_$runId")
            $backupDir = Join-Path $Ctx.Paths.FlutterRoot (".flutter_backup_$runId")
            $errLog = Join-Path $env:TEMP ("winrar_flutter_$runId.log")

            try {
                New-Item -ItemType Directory -Path $stageParent -Force | Out-Null
                $procRes = Invoke-ExtractorCommand -Extractor $extractor -ArchivePath $filePath -DestinationPath $stageParent -ErrorLogPath $errLog
                if ($procRes.ExitCode -lt 0 -or $procRes.ExitCode -gt 1) {
                    $detail = Get-WinRARErrorLogSummary -ErrorLogPath $errLog
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "Flutter extraction failed (exit $($procRes.ExitCode)). $detail".Trim() }
                }

                $stagedFlutter = Join-Path $stageParent "flutter"
                if (-not (Test-Path (Join-Path $stagedFlutter "bin\flutter.bat"))) {
                    if (Test-Path (Join-Path $stageParent "bin\flutter.bat")) {
                        $stagedFlutter = $stageParent
                    } else {
                        return [PSCustomObject]@{ Success = $false; Path = $null; Error = "flutter\bin\flutter.bat not found after extraction." }
                    }
                }

                $hadOld = Test-Path $flutterDir
                if ($hadOld) {
                    Move-Item -Path $flutterDir -Destination $backupDir -Force
                }
                try {
                    Move-Item -Path $stagedFlutter -Destination $flutterDir -Force
                    if ($hadOld -and (Test-Path $backupDir)) {
                        Remove-Item -Path $backupDir -Recurse -Force -ErrorAction SilentlyContinue
                    }
                } catch {
                    if ($hadOld -and -not (Test-Path $flutterDir) -and (Test-Path $backupDir)) {
                        Move-Item -Path $backupDir -Destination $flutterDir -Force -ErrorAction SilentlyContinue
                    }
                    throw
                }

                return [PSCustomObject]@{ Success = $true; Path = $flutterDir; Error = "" }
            } catch {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = $_.Exception.Message }
            } finally {
                if (Test-Path $stageParent) { Remove-Item -Path $stageParent -Recurse -Force -ErrorAction SilentlyContinue }
                if (Test-Path $errLog) { Remove-Item -Path $errLog -Force -ErrorAction SilentlyContinue }
            }
        }
        ApplyEnv    = {
            param($Ctx, $InstallPath)
            $flutterBin = Join-Path $Ctx.Paths.FlutterRoot "flutter\bin"
            # Only remove old flutter\bin AFTER verifying new flutter.bat exists!
            if (Test-Path (Join-Path $flutterBin "flutter.bat")) {
                Remove-RegistryPathEntries -Pattern "*\flutter\bin" -Scope $Ctx.PathScope
                Add-RegistryPathEntries -Entries @($flutterBin) -Scope $Ctx.PathScope -RequireExisting | Out-Null
            }
        }
        Verify      = {
            param($Ctx)
            $flutterDir = Join-Path $Ctx.Paths.FlutterRoot "flutter"
            $bat = Join-Path $flutterDir "bin\flutter.bat"
            if (-not (Test-Path $bat)) {
                return [PSCustomObject]@{ Success = $false; Version = $null; Path = $flutterDir }
            }
            $ver = Get-InstalledFlutterVersion -FlutterDir $flutterDir
            return [PSCustomObject]@{ Success = ($null -ne $ver); Version = $ver; Path = $flutterDir }
        }
    }
}
