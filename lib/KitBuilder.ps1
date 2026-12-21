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
    return @("daemon", "native", "notifications", "*.lock", "*.lck", "*.tmp", "buildOutputCleanup")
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
        if ($ex.StartsWith("*")) {
            $xFlags.Add("-x$ex")
        } else {
            $xFlags.Add("-x*$ex*")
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
        $cRes = Invoke-ExternalProcess -FilePath "cmd.exe" -ArgumentList @("/c", $FlutterBatPath, "create", "--platforms=android", $tempProj) -TimeoutSeconds 180
        if ($cRes.ExitCode -ne 0) {
            return [PSCustomObject]@{ Success = $false; Error = "flutter create failed (exit $($cRes.ExitCode)): $($cRes.StdErr)" }
        }

        Write-SetupLog -Message "Running 'flutter build apk --debug' to download all matching Gradle & Android SDK dependencies..." -Level STEP
        $bRes = Invoke-ExternalProcess -FilePath "cmd.exe" -ArgumentList @("/c", $FlutterBatPath, "build", "apk", "--debug") -WorkingDirectory $tempProj -TimeoutSeconds $TimeoutSeconds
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
        $cRes = Invoke-ExternalProcess -FilePath "cmd.exe" -ArgumentList @("/c", $FlutterBatPath, "create", "--platforms=android", $tmpApp) -TimeoutSeconds 180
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
