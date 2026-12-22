#Requires -Version 5.1
<#
.SYNOPSIS
    Gradle offline cache component (optional).
    Verifies .gradle\caches instead of checking if %USERPROFILE% is non-empty!
#>

function New-GradleComponent {
    return [PSCustomObject]@{
        Name        = "Gradle"
        DisplayName = "Gradle Cache"
        Required    = $false
        DependsOn   = @()
        Test        = {
            param($Ctx)
            $gradleDir = if ($Ctx.Paths.GradleUserHome) { $Ctx.Paths.GradleUserHome } else { Join-Path $Ctx.Paths.GradleParent ".gradle" }
            $cachesDir = Join-Path $gradleDir "caches"
            if (Test-Path $cachesDir) {
                $items = @(Get-ChildItem -Path $cachesDir -ErrorAction SilentlyContinue)
                if ($items.Count -gt 0) {
                    return [PSCustomObject]@{ State = "Healthy"; Version = $null; Path = $gradleDir; Detail = ".gradle\caches present" }
                }
            }
            return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $gradleDir; Detail = ".gradle\caches not found" }
        }
        Resolve     = {
            param($Ctx)
            if ($Ctx.Mode -eq "Official") {
                return [PSCustomObject]@{
                    SourceType = "Unavailable"; LocalPath = $null; DownloadUrl = $null; UpdateAvailable = $false;
                    NeedsElevation = $false; Reason = "Official mode: Gradle downloads dependencies automatically on first build."
                }
            }
            $src = Resolve-ComponentSource -ComponentName "Gradle" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @(".gradle*.rar", ".gradle*.zip", ".gradle*.7z", ".gradle*.tar.gz") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $false -Offline
            $src | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue $false -Force
            return $src
        }
        Install     = {
            param($Ctx, $Source)
            if ($Source.SourceType -ne "Local") {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No local Gradle cache archive." }
            }
            $ext = Get-ArchiveExtension -ArchivePath $Source.LocalPath
            $extractor = Find-ExtractorTool -ArchiveExtension $ext
            if (-not $extractor) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No extractor available for $($Source.LocalPath)" }
            }

            $parent = $Ctx.Paths.GradleParent
            Ensure-TrackedDirectory -Path $parent | Out-Null
            $exRes = Expand-ArchiveAtomic -ArchivePath $Source.LocalPath -DestinationPath $parent -Extractor $extractor -ExpectedMarkerRelativePath ".gradle\caches" -MergeIntoDestination
            if (-not $exRes.Success) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = $exRes.Error }
            }
            $gradleDir = Join-Path $parent ".gradle"
            return [PSCustomObject]@{ Success = $true; Path = $gradleDir; Error = "" }
        }
        ApplyEnv    = {
            param($Ctx, $InstallPath)
            if ($Ctx.Paths.GradleUserHome) {
                Set-SetupEnvVar -Name "GRADLE_USER_HOME" -Value $Ctx.Paths.GradleUserHome -Scope $Ctx.PathScope
            }
        }
        Verify      = {
            param($Ctx)
            $gradleDir = if ($Ctx.Paths.GradleUserHome) { $Ctx.Paths.GradleUserHome } else { Join-Path $Ctx.Paths.GradleParent ".gradle" }
            $ok = Test-Path (Join-Path $gradleDir "caches")
            return [PSCustomObject]@{ Success = $ok; Version = $null; Path = $gradleDir }
        }
    }
}
