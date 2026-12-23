#Requires -Version 5.1
<#
.SYNOPSIS
    Minimal Pub Cache component (optional, Offline mode).
    Ensures 'flutter create --offline' succeeds on a brand-new offline PC
    by providing cached template packages (flutter_lints, cupertino_icons, etc.).
#>

function New-PubCacheComponent {
    return [PSCustomObject]@{
        Name        = "PubCache"
        DisplayName = "Flutter Pub Cache (Offline)"
        Required    = $false
        DependsOn   = @("Flutter")
        Test        = {
            param($Ctx)
            $pubDir = $Ctx.Paths.PubCacheDir
            $hosted = Join-Path $pubDir "hosted\pub.dev"
            if (Test-Path $hosted) {
                $pkgs = @(Get-ChildItem -Path $hosted -Directory -ErrorAction SilentlyContinue)
                if ($pkgs.Count -gt 0) {
                    $hasLints = (@($pkgs | Where-Object { $_.Name -like 'flutter_lints-*' }).Count -gt 0)
                    $hasIcons = (@($pkgs | Where-Object { $_.Name -like 'cupertino_icons-*' }).Count -gt 0)
                    if (-not $hasLints -or -not $hasIcons) {
                        return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $pubDir; Detail = "Old Pub\Cache missing offline Flutter template packages (flutter_lints/cupertino_icons)" }
                    }
                    return [PSCustomObject]@{ State = "Healthy"; Version = $null; Path = $pubDir; Detail = "Pub\Cache present ($($pkgs.Count) packages)" }
                }
            }
            return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $pubDir; Detail = "Pub\Cache empty or missing" }
        }
        Resolve     = {
            param($Ctx)
            if ($Ctx.Mode -eq "Official") {
                return [PSCustomObject]@{
                    SourceType = "Unavailable"; LocalPath = $null; DownloadUrl = $null; UpdateAvailable = $false;
                    NeedsElevation = $false; Reason = "Official mode: Pub downloads packages on demand."
                }
            }
            $src = Resolve-ComponentSource -ComponentName "PubCache" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @("pub-cache*.rar", "pub-cache*.zip", "pub-cache*.7z", "pub-cache*.tar.gz") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $false -Offline
            $src | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue $false -Force
            return $src
        }
        Install     = {
            param($Ctx, $Source)
            if ($Source.SourceType -ne "Local") {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No local pub-cache archive." }
            }
            $ext = Get-ArchiveExtension -ArchivePath $Source.LocalPath
            $extractor = Find-ExtractorTool -ArchiveExtension $ext
            if (-not $extractor) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No extractor available for $($Source.LocalPath)" }
            }

            $pubDir = $Ctx.Paths.PubCacheDir
            Ensure-TrackedDirectory -Path $pubDir | Out-Null
            $exRes = Expand-ArchiveAtomic -ArchivePath $Source.LocalPath -DestinationPath $pubDir -Extractor $extractor -ExpectedMarkerRelativePath "hosted\pub.dev" -MergeIntoDestination
            if (-not $exRes.Success) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = $exRes.Error }
            }
            return [PSCustomObject]@{ Success = $true; Path = $pubDir; Error = "" }
        }
        ApplyEnv    = {
            param($Ctx, $InstallPath)
            if ($Ctx.Paths.PubCacheEnvVar) {
                Set-SetupEnvVar -Name "PUB_CACHE" -Value $Ctx.Paths.PubCacheEnvVar -Scope $Ctx.PathScope
            }
        }
        Verify      = {
            param($Ctx)
            $pubDir = $Ctx.Paths.PubCacheDir
            $ok = Test-Path (Join-Path $pubDir "hosted\pub.dev")
            return [PSCustomObject]@{ Success = $ok; Version = $null; Path = $pubDir }
        }
    }
}
