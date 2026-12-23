#Requires -Version 5.1
<#
.SYNOPSIS
    Gradle offline cache component (optional).
    Verifies not only that .gradle\caches exists, but also that the exact Gradle distribution
    required by Flutter (e.g. 9.5.0) is present AND complete (contains gradle-daemon-protocol
    and gradle-native JARs) so old Gradle 7/8 caches or corrupted partial unpacks are upgraded/repaired!
#>

function Get-ExpectedGradleVersionForFlutter {
    param([string]$FlutterRoot)
    if ([string]::IsNullOrWhiteSpace($FlutterRoot)) { return $null }
    $gradleUtils = Join-Path $FlutterRoot "flutter\packages\flutter_tools\lib\src\android\gradle_utils.dart"
    if (-not (Test-Path $gradleUtils)) { return $null }
    try {
        $txt = Get-Content -Path $gradleUtils -Raw -ErrorAction Stop
        if ($txt -match "templateDefaultGradleVersion\s*=\s*'(\d+\.\d+(?:\.\d+)?)'") {
            return $Matches[1]
        }
    } catch { }
    return $null
}

function Test-GradleCacheComplete {
    param(
        [Parameter(Mandatory = $true)][string]$GradleDir,
        [string]$RequiredGradleVersion = ""
    )
    $cachesDir = Join-Path $GradleDir "caches"
    if (-not (Test-Path $cachesDir)) {
        return [PSCustomObject]@{ Complete = $false; State = "Missing"; Detail = ".gradle\caches not found" }
    }
    $cacheItems = @(Get-ChildItem -Path $cachesDir -ErrorAction SilentlyContinue)
    if ($cacheItems.Count -eq 0) {
        return [PSCustomObject]@{ Complete = $false; State = "Missing"; Detail = ".gradle\caches is empty" }
    }

    if (-not [string]::IsNullOrWhiteSpace($RequiredGradleVersion)) {
        $distsRoot = Join-Path $GradleDir "wrapper\dists"
        $distDirs = @(Get-ChildItem -Path $distsRoot -Directory -Filter "gradle-$RequiredGradleVersion-*" -ErrorAction SilentlyContinue)
        if ($distDirs.Count -eq 0) {
            return [PSCustomObject]@{ Complete = $false; State = "Broken"; Detail = "Old Gradle cache found; missing Gradle $RequiredGradleVersion required by Flutter" }
        }
        $hasDaemonProto = $false
        $hasGradleNative = $false
        foreach ($d in $distDirs) {
            # Inspect ONLY <hash>\gradle-*\lib\ (instant & avoids MAX_PATH errors inside docs\kotlin-dsl\)
            $hashDirs = @(Get-ChildItem -Path $d.FullName -Directory -ErrorAction SilentlyContinue)
            foreach ($h in $hashDirs) {
                $verDirs = @(Get-ChildItem -Path $h.FullName -Directory -Filter "gradle-$RequiredGradleVersion*" -ErrorAction SilentlyContinue)
                foreach ($v in $verDirs) {
                    $libDir = Join-Path $v.FullName "lib"
                    if (Test-Path $libDir) {
                        if (@(Get-ChildItem -Path $libDir -File -Filter "gradle-daemon-protocol-$RequiredGradleVersion*.jar" -ErrorAction SilentlyContinue).Count -gt 0) {
                            $hasDaemonProto = $true
                        }
                        if (@(Get-ChildItem -Path $libDir -File -Filter "gradle-native-$RequiredGradleVersion*.jar" -ErrorAction SilentlyContinue).Count -gt 0) {
                            $hasGradleNative = $true
                        }
                    }
                }
            }
        }
        if (-not $hasDaemonProto -or -not $hasGradleNative) {
            return [PSCustomObject]@{ Complete = $false; State = "Broken"; Detail = "Gradle $RequiredGradleVersion distribution is corrupted/incomplete (missing gradle-daemon-protocol or gradle-native JAR)" }
        }
        $modFiles = Join-Path $GradleDir "caches\modules-2\files-2.1"
        if (-not (Test-Path $modFiles) -or (@(Get-ChildItem -Path $modFiles -Directory -ErrorAction SilentlyContinue).Count -eq 0)) {
            return [PSCustomObject]@{ Complete = $false; State = "Broken"; Detail = "Gradle $RequiredGradleVersion present but offline Maven cache (modules-2) is missing" }
        }
        return [PSCustomObject]@{ Complete = $true; State = "Healthy"; Detail = ".gradle ready (Gradle $RequiredGradleVersion + offline caches)" }
    }

    return [PSCustomObject]@{ Complete = $true; State = "Healthy"; Detail = ".gradle\caches present" }
}

function New-GradleComponent {
    return [PSCustomObject]@{
        Name        = "Gradle"
        DisplayName = "Gradle Cache"
        Required    = $false
        DependsOn   = @()
        Test        = {
            param($Ctx)
            $gradleDir = if ($Ctx.Paths.GradleUserHome) { $Ctx.Paths.GradleUserHome } else { Join-Path $Ctx.Paths.GradleParent ".gradle" }
            $reqVer = if ($Ctx.Paths -and $Ctx.Paths.FlutterRoot) { Get-ExpectedGradleVersionForFlutter -FlutterRoot $Ctx.Paths.FlutterRoot } else { $null }
            $chk = Test-GradleCacheComplete -GradleDir $gradleDir -RequiredGradleVersion $reqVer
            return [PSCustomObject]@{ State = $chk.State; Version = $reqVer; Path = $gradleDir; Detail = $chk.Detail }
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
            $gradleDir = Join-Path $parent ".gradle"

            # If a broken/corrupted Gradle distribution for the required version already exists,
            # clean ONLY that broken distribution folder before merging so no corrupt partial state remains
            $reqVer = if ($Ctx.Paths -and $Ctx.Paths.FlutterRoot) { Get-ExpectedGradleVersionForFlutter -FlutterRoot $Ctx.Paths.FlutterRoot } else { $null }
            if ($reqVer -and (Test-Path (Join-Path $gradleDir "wrapper\dists"))) {
                $chkBefore = Test-GradleCacheComplete -GradleDir $gradleDir -RequiredGradleVersion $reqVer
                if (-not $chkBefore.Complete -or $Ctx.Force) {
                    Get-ChildItem -Path (Join-Path $gradleDir "wrapper\dists") -Directory -Filter "gradle-$reqVer-*" -ErrorAction SilentlyContinue |
                        ForEach-Object { Remove-DirectoryForce -Path $_.FullName }
                }
            }

            $exRes = Expand-ArchiveAtomic -ArchivePath $Source.LocalPath -DestinationPath $parent -Extractor $extractor -ExpectedMarkerRelativePath ".gradle\caches" -MergeIntoDestination
            if (-not $exRes.Success) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = $exRes.Error }
            }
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
            $reqVer = if ($Ctx.Paths -and $Ctx.Paths.FlutterRoot) { Get-ExpectedGradleVersionForFlutter -FlutterRoot $Ctx.Paths.FlutterRoot } else { $null }
            $chk = Test-GradleCacheComplete -GradleDir $gradleDir -RequiredGradleVersion $reqVer
            return [PSCustomObject]@{ Success = $chk.Complete; Version = $reqVer; Path = $gradleDir }
        }
    }
}
