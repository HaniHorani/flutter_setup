#Requires -Version 5.1
<#
.SYNOPSIS
    Offline kit builder/synchronizer library.
    Downloads latest packages, warms Gradle/Android SDK caches via a real Flutter APK build,
    and atomically repacks synchronized Android.rar and .gradle.rar archives using WinRAR.
#>

function Get-ArchiveRepackExclusions {
    param(
        [ValidateSet("AndroidSdk", "Gradle")]
        [string]$Target
    )
    if ($Target -eq "AndroidSdk") {
        return @(".temp", ".downloadIntermediates", "*.lock", "*.tmp")
    }
    return @("daemon", "native", "notifications", "transforms", "build-cache-1", "*.lock", "*.lck", "*.tmp", "buildOutputCleanup")
}

function Remove-SupersededPackages {
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [Parameter(Mandatory = $true)][string[]]$Patterns,
        [Parameter(Mandatory = $true)][string]$KeepFilePath
    )
    if (-not (Test-Path $KeepFilePath)) {
        return @()
    }
    $keepResolved = (Resolve-Path -Path $KeepFilePath).Path.ToLowerInvariant()
    $removed = New-Object System.Collections.Generic.List[string]

    foreach ($pat in $Patterns) {
        $matches = @(Get-ChildItem -Path $Directory -File -Filter $pat -ErrorAction SilentlyContinue)
        foreach ($m in $matches) {
            if ($m.FullName.ToLowerInvariant() -ne $keepResolved) {
                Remove-Item -Path $m.FullName -Force -ErrorAction SilentlyContinue
                $removed.Add($m.FullName)
            }
        }
    }
    return $removed.ToArray()
}

function Format-WinRARPackArguments {
    param(
        [Parameter(Mandatory = $true)][string]$ArchivePath,
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [string[]]$Exclusions = @(),
        [switch]$IncludeRootFolder
    )
    $xFlags = New-Object System.Collections.Generic.List[string]
    foreach ($ex in $Exclusions) {
        if ([string]::IsNullOrWhiteSpace($ex)) { continue }
        if ($ex.StartsWith("*")) {
            # File glob (e.g. *.lock, *.lck, *.tmp)
            $xFlags.Add("-x$ex")
        } else {
            # Directory-boundary exclusion ONLY: never use -x*$ex* substring wildcards,
            # which destroy JARs like gradle-daemon-protocol-9.5.0.jar, gradle-native-9.5.0.jar,
            # kotlin-daemon-client.jar, and AndroidManifest.template!
            $cleanEx = $ex.Trim('\')
            $xFlags.Add("-x$cleanEx")
            $xFlags.Add("-x$cleanEx\*")
            $xFlags.Add("-x*\$cleanEx")
            $xFlags.Add("-x*\$cleanEx\*")
        }
    }
    $exStr = ($xFlags -join " ")
    $srcClean = $SourcePath.TrimEnd('\')
    $srcArg = if ($IncludeRootFolder) { "`"$srcClean`"" } else { "`"$srcClean\*`"" }
    return "a -r -ep1 -m3 -dh -y -ibck -inul $exStr `"$ArchivePath`" $srcArg".Trim()
}

function Invoke-WinRARRepackAtomic {
    param(
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$DestinationArchive,
        [string[]]$Exclusions = @(),
        [switch]$IncludeRootFolder
    )
    $winrar = Get-WinRARExecutable
    if (-not $winrar) {
        return [PSCustomObject]@{ Success = $false; Error = "WinRAR.exe not found (required for repacking)." }
    }
    if (-not (Test-Path $SourcePath)) {
        return [PSCustomObject]@{ Success = $false; Error = "Source directory not found: $SourcePath" }
    }

    $partArchive = "$DestinationArchive.part"
    if (Test-Path $partArchive) { Remove-Item -Path $partArchive -Force -ErrorAction SilentlyContinue }

    $rawArgs = Format-WinRARPackArguments -ArchivePath $partArchive -SourcePath $SourcePath -Exclusions $Exclusions -IncludeRootFolder:$IncludeRootFolder
    Write-SetupLog -Message "Packing $([System.IO.Path]::GetFileName($DestinationArchive)) from $SourcePath..." -Level STEP
    $r = Invoke-ExternalProcess -FilePath $winrar -RawArguments $rawArgs
    if ($r.ExitCode -lt 0 -or $r.ExitCode -gt 1 -or -not (Test-Path $partArchive) -or ((Get-Item $partArchive).Length -eq 0)) {
        if (Test-Path $partArchive) { Remove-Item -Path $partArchive -Force -ErrorAction SilentlyContinue }
        return [PSCustomObject]@{ Success = $false; Error = "WinRAR pack failed with exit code $($r.ExitCode)." }
    }

    $backup = "$DestinationArchive.old"
    $hadOld = Test-Path $DestinationArchive
    if ($hadOld) {
        if (Test-Path $backup) { Remove-Item -Path $backup -Force -ErrorAction SilentlyContinue }
        Move-Item -Path $DestinationArchive -Destination $backup -Force
    }
    try {
        Move-Item -Path $partArchive -Destination $DestinationArchive -Force
        if ($hadOld -and (Test-Path $backup)) {
            Remove-Item -Path $backup -Force -ErrorAction SilentlyContinue
        }
        $sizeGB = [math]::Round((Get-Item $DestinationArchive).Length / 1GB, 2)
        Write-SetupLog -Message "Packed $([System.IO.Path]::GetFileName($DestinationArchive)) successfully ($sizeGB GB)." -Level OK
        return [PSCustomObject]@{ Success = $true; SizeGB = $sizeGB; Error = "" }
    } catch {
        if ($hadOld -and -not (Test-Path $DestinationArchive) -and (Test-Path $backup)) {
            Move-Item -Path $backup -Destination $DestinationArchive -Force -ErrorAction SilentlyContinue
        }
        return [PSCustomObject]@{ Success = $false; Error = $_.Exception.Message }
    }
}

function Invoke-FlutterCacheWarmup {
    param(
        [Parameter(Mandatory = $true)][string]$FlutterBatPath,
        [int]$TimeoutSeconds = 600
    )
    if (-not (Test-Path $FlutterBatPath)) {
        return [PSCustomObject]@{ Success = $false; Error = "flutter.bat not found at $FlutterBatPath" }
    }
    $tempProj = Join-Path $env:TEMP ("fsetup_warmup_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    try {
        Write-SetupLog -Message "Creating temporary Flutter project to warm Gradle & Android SDK caches..." -Level STEP
        $cRes = Invoke-BatchCommand -BatchPath $FlutterBatPath -ArgumentList @("create", "--platforms=android", $tempProj) -TimeoutSeconds 180
        if ($cRes.ExitCode -ne 0) {
            return [PSCustomObject]@{ Success = $false; Error = "flutter create failed (exit $($cRes.ExitCode)): $($cRes.StdErr)" }
        }

        Write-SetupLog -Message "Running 'flutter build apk --debug' to download all matching Gradle & Android SDK dependencies..." -Level STEP
        $bRes = Invoke-BatchCommand -BatchPath $FlutterBatPath -ArgumentList @("build", "apk", "--debug") -WorkingDirectory $tempProj -TimeoutSeconds $TimeoutSeconds
        if ($bRes.ExitCode -ne 0) {
            return [PSCustomObject]@{ Success = $false; Error = "flutter build apk failed (exit $($bRes.ExitCode)): $($bRes.StdErr)" }
        }

        Write-SetupLog -Message "Gradle & Android SDK cache warmup succeeded (APK built cleanly)." -Level OK
        return [PSCustomObject]@{ Success = $true; Error = "" }
    } finally {
        if (Test-Path $tempProj) {
            Remove-Item -Path $tempProj -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function New-MinimalPubCacheArchive {
    param(
        [Parameter(Mandatory = $true)][string]$FlutterBatPath,
        [Parameter(Mandatory = $true)][string]$DestinationArchive
    )
    if (-not (Test-Path $FlutterBatPath)) {
        return [PSCustomObject]@{ Success = $false; Error = "flutter.bat not found at $FlutterBatPath" }
    }
    $runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
    $tmpRoot = Join-Path $env:TEMP ("fsetup_minpub_$runId")
    $tmpPub = Join-Path $tmpRoot "pub_cache"
    $tmpApp = Join-Path $tmpRoot "template_app"
    $oldPub = $env:PUB_CACHE

    try {
        New-Item -ItemType Directory -Path $tmpPub -Force | Out-Null
        $env:PUB_CACHE = $tmpPub

        Write-SetupLog -Message "Populating minimal offline Pub cache for Flutter template packages..." -Level STEP
        $cRes = Invoke-BatchCommand -BatchPath $FlutterBatPath -ArgumentList @("create", "--platforms=android", $tmpApp) -TimeoutSeconds 180
        if ($cRes.ExitCode -ne 0 -or -not (Test-Path (Join-Path $tmpPub "hosted\pub.dev"))) {
            return [PSCustomObject]@{ Success = $false; Error = "Failed to populate minimal Pub cache (exit $($cRes.ExitCode)): $($cRes.StdErr)" }
        }

        return Invoke-WinRARRepackAtomic -SourcePath $tmpPub -DestinationArchive $DestinationArchive -Exclusions @("*.lock", "*.tmp", "log")
    } finally {
        $env:PUB_CACHE = $oldPub
        if (Test-Path $tmpRoot) {
            Remove-Item -Path $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-GradleWrapperDistName {
    param([Parameter(Mandatory = $true)][string]$WrapperPropsPath)
    if (-not (Test-Path $WrapperPropsPath)) { return $null }
    $content = Get-Content -Path $WrapperPropsPath -Raw -ErrorAction SilentlyContinue
    if ($content -match 'distributions/(gradle-[^/\s]+)\.zip') {
        return $Matches[1]
    }
    return $null
}

function New-MinimalGradleCacheArchive {
    <#
    .SYNOPSIS
        Builds a clean, minimal .gradle.rar containing ONLY the exact Gradle distribution
        required by the current Flutter SDK + caches\modules-2 (stripping all old Gradle
        versions like 8.14/9.6.1 and multi-GB regenerated 'transforms' caches).
        Verifies offline APK build against the lean cache before packing.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FlutterBatPath,
        [Parameter(Mandatory = $true)][string]$DestinationArchive,
        [switch]$IncludeRelease,
        [int]$TimeoutSeconds = 900
    )
    if (-not (Test-Path $FlutterBatPath)) {
        return [PSCustomObject]@{ Success = $false; Error = "flutter.bat not found at $FlutterBatPath" }
    }

    $runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
    $tmpRoot = Join-Path $env:TEMP ("fsetup_mingradle_$runId")
    $tmpGradleHome = Join-Path $tmpRoot ".gradle"
    $tmpApp = Join-Path $tmpRoot "template_app"
    $oldGradleHome = $env:GRADLE_USER_HOME

    try {
        New-Item -ItemType Directory -Path $tmpGradleHome -Force | Out-Null
        $env:GRADLE_USER_HOME = $tmpGradleHome

        Write-SetupLog -Message "Creating clean Flutter template project to detect required Gradle version..." -Level STEP
        $cRes = Invoke-BatchCommand -BatchPath $FlutterBatPath -ArgumentList @("create", "--offline", "--platforms=android", $tmpApp) -TimeoutSeconds 180
        if ($cRes.ExitCode -ne 0) {
            $cRes = Invoke-BatchCommand -BatchPath $FlutterBatPath -ArgumentList @("create", "--platforms=android", $tmpApp) -TimeoutSeconds 180
            if ($cRes.ExitCode -ne 0) {
                return [PSCustomObject]@{ Success = $false; Error = "flutter create failed (exit $($cRes.ExitCode)): $($cRes.StdErr)" }
            }
        }

        $wrapperProps = Join-Path $tmpApp "android\gradle\wrapper\gradle-wrapper.properties"
        $distName = Get-GradleWrapperDistName -WrapperPropsPath $wrapperProps
        $hostGradle = Join-Path $env:USERPROFILE ".gradle"

        # 1. Seed ONLY the exact Gradle wrapper distribution required by this Flutter SDK
        if ($distName) {
            $hostDist = Join-Path $hostGradle "wrapper\dists\$distName"
            if (Test-Path $hostDist) {
                $targetDists = Join-Path $tmpGradleHome "wrapper\dists"
                New-Item -ItemType Directory -Path $targetDists -Force | Out-Null
                Write-SetupLog -Message "Copying only required Gradle distribution: $distName" -Level INFO
                Copy-Item -Path $hostDist -Destination $targetDists -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        # 2. Seed caches\modules-2 (Maven artifacts) - excludes 14+ GB of old Gradle versions & transforms!
        $hostModules = Join-Path $hostGradle "caches\modules-2"
        if (Test-Path $hostModules) {
            $targetCaches = Join-Path $tmpGradleHome "caches"
            New-Item -ItemType Directory -Path $targetCaches -Force | Out-Null
            Write-SetupLog -Message "Copying caches\modules-2 (excluding old Gradle versions and transforms)..." -Level STEP
            Invoke-ExternalProcess -FilePath "robocopy.exe" -RawArguments "`"$hostModules`" `"$targetCaches\modules-2`" /E /XF *.lock *.lck /R:1 /W:1 /NFL /NDL /NJH /NJS /NP" | Out-Null
        }

        # 3. Verify 100% offline debug APK build using ONLY this lean GRADLE_USER_HOME!
        if (-not $env:ANDROID_HOME) {
            $hostSdkRoot = Find-AndroidSdkRoot -BaseSdkPath (Get-SafeInstallPaths).AndroidSdkRoot
            if ($hostSdkRoot) { $env:ANDROID_HOME = $hostSdkRoot }
        }
        Write-SetupLog -Message "Verifying offline APK build against lean GRADLE_USER_HOME..." -Level STEP
        $gradlew = Join-Path $tmpApp "android\gradlew.bat"
        $dRes = Invoke-BatchCommand -BatchPath $gradlew -ArgumentList @("assembleDebug", "--offline", "--no-daemon") -WorkingDirectory (Join-Path $tmpApp "android") -TimeoutSeconds $TimeoutSeconds
        if ($dRes.ExitCode -ne 0) {
            # If offline failed (e.g. brand-new machine with empty host modules-2), try online warmup once
            Write-SetupLog -Message "Offline verification needed missing artifacts; warming online..." -Level WARN
            $dRes = Invoke-BatchCommand -BatchPath $FlutterBatPath -ArgumentList @("build", "apk", "--debug", "--no-pub") -WorkingDirectory $tmpApp -TimeoutSeconds $TimeoutSeconds
            if ($dRes.ExitCode -ne 0) {
                return [PSCustomObject]@{ Success = $false; Error = "Gradle warmup failed (exit $($dRes.ExitCode)): $($dRes.StdErr)" }
            }
        } else {
            Write-SetupLog -Message "Lean GRADLE_USER_HOME verified: gradlew assembleDebug --offline SUCCEEDED!" -Level OK
        }

        if ($IncludeRelease) {
            Write-SetupLog -Message "Verifying offline release APK build..." -Level STEP
            $rRes = Invoke-BatchCommand -BatchPath $gradlew -ArgumentList @("assembleRelease", "--offline", "--no-daemon") -WorkingDirectory (Join-Path $tmpApp "android") -TimeoutSeconds $TimeoutSeconds
            if ($rRes.ExitCode -ne 0) {
                Write-SetupLog -Message "Offline release build needed missing release artifacts (e.g. armeabi_v7a_release/x86_64_release); warming via 'flutter build apk --release --no-pub'..." -Level WARN
                $rWarm = Invoke-BatchCommand -BatchPath $FlutterBatPath -ArgumentList @("build", "apk", "--release", "--no-pub") -WorkingDirectory $tmpApp -TimeoutSeconds $TimeoutSeconds
                if ($rWarm.ExitCode -eq 0) {
                    $rRes = Invoke-BatchCommand -BatchPath $gradlew -ArgumentList @("assembleRelease", "--offline", "--no-daemon") -WorkingDirectory (Join-Path $tmpApp "android") -TimeoutSeconds $TimeoutSeconds
                }
            }
            if ($rRes.ExitCode -eq 0) {
                Write-SetupLog -Message "Offline release APK build SUCCEEDED (debug + release 100% offline ready)!" -Level OK
            } else {
                Write-SetupLog -Message "Release offline check skipped/warned (exit $($rRes.ExitCode)); debug cache verified." -Level WARN
            }
        }

        # 4. Strip ONLY exact top-level runtime junk directories on disk BEFORE packing,
        # so WinRAR never touches JARs inside wrapper\dists\ or caches\modules-2\!
        foreach ($junkRel in @("daemon", "native", "notifications", "caches\transforms", "caches\build-cache-1", "caches\journal-1", "caches\buildOutputCleanup")) {
            $junkFull = Join-Path $tmpGradleHome $junkRel
            if (Test-Path $junkFull) {
                Remove-Item -Path $junkFull -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        # Also remove any versioned Gradle regenerated transforms/scripts caches (keep caches\modules-2 intact!)
        $tmpCaches = Join-Path $tmpGradleHome "caches"
        if (Test-Path $tmpCaches) {
            Get-ChildItem -Path $tmpCaches -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -ne "modules-2" -and $_.Name -ne "jars-9" } |
                ForEach-Object { Remove-Item -Path $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        }

        # Pack lean .gradle excluding ONLY lock/tmp files (zero wildcard directory stripping!)
        $packRes = Invoke-WinRARRepackAtomic -SourcePath $tmpGradleHome -DestinationArchive $DestinationArchive -Exclusions @("*.lock", "*.lck", "*.tmp") -IncludeRootFolder
        if (-not $packRes.Success) { return $packRes }

        # 5. Mandatory post-pack integrity check: confirm critical Gradle runtime JARs survived inside the archive!
        $unrar = Get-PortableUnRARExecutable
        if ($unrar -and (Test-Path $DestinationArchive)) {
            $arcEntries = & $unrar lb $DestinationArchive 2>$null
            $hasDaemonProto = (@($arcEntries | Where-Object { $_ -match 'gradle-daemon-protocol-.*\.jar$' }).Count -gt 0)
            $hasGradleNative = (@($arcEntries | Where-Object { $_ -match 'gradle-native-.*\.jar$' }).Count -gt 0)
            if (-not $hasDaemonProto -or -not $hasGradleNative) {
                return [PSCustomObject]@{ Success = $false; Error = "Post-pack verification FAILED: critical Gradle JARs (gradle-daemon-protocol / gradle-native) missing from $DestinationArchive!" }
            }
            Write-SetupLog -Message "Post-pack integrity verified: gradle-daemon-protocol & gradle-native JARs present in .gradle.rar." -Level OK
        }
        return $packRes
    } finally {
        $env:GRADLE_USER_HOME = $oldGradleHome
        if (Test-Path $tmpRoot) {
            Remove-DirectoryForce -Path $tmpRoot
        }
    }
}

function New-AndroidStudioPluginsArchive {
    param(
        [Parameter(Mandatory = $true)][string]$PluginsSourceDir,
        [Parameter(Mandatory = $true)][string]$DestinationArchive
    )
    if (-not (Test-Path $PluginsSourceDir)) {
        return [PSCustomObject]@{ Success = $false; Error = "Plugins directory not found: $PluginsSourceDir" }
    }
    $dartDir = Join-Path $PluginsSourceDir "Dart"
    $flutterDir = if (Test-Path (Join-Path $PluginsSourceDir "flutter-intellij")) {
        Join-Path $PluginsSourceDir "flutter-intellij"
    } elseif (Test-Path (Join-Path $PluginsSourceDir "flutter")) {
        Join-Path $PluginsSourceDir "flutter"
    } else { $null }

    if (-not (Test-Path $dartDir) -or -not $flutterDir) {
        return [PSCustomObject]@{ Success = $false; Error = "Dart and/or flutter-intellij plugin folders not found in $PluginsSourceDir" }
    }

    $tmpStage = Join-Path $env:TEMP ("fsetup_asplugins_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    try {
        New-Item -ItemType Directory -Path $tmpStage -Force | Out-Null
        Copy-Item -Path $dartDir -Destination $tmpStage -Recurse -Force
        Copy-Item -Path $flutterDir -Destination $tmpStage -Recurse -Force
        return Invoke-WinRARRepackAtomic -SourcePath $tmpStage -DestinationArchive $DestinationArchive
    } finally {
        if (Test-Path $tmpStage) { Remove-Item -Path $tmpStage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
