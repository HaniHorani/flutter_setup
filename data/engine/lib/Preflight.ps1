#Requires -Version 5.1
<#
.SYNOPSIS
    Preflight checks: OS architecture, safe path redirection, per-drive disk space,
    and locked process detection/stopping.
#>

function Get-SafeFallbackRoot {
    param([string]$PreferredRoot = "C:\src")
    if (Test-Path $PreferredRoot) {
        if (Test-DirectoryWritable -Path $PreferredRoot) { return $PreferredRoot }
    } elseif (Test-DirectoryWritable -Path (Split-Path -Parent $PreferredRoot)) {
        return $PreferredRoot
    }
    # Fallback for locked-down non-admin PCs where C:\ root is not writable:
    # C:\Users\Public\FlutterDev is clean ASCII with no spaces and writable by standard users
    if ($env:PUBLIC -and (Test-IsSafePath -Path $env:PUBLIC)) {
        return (Join-Path $env:PUBLIC "FlutterDev")
    }
    return $PreferredRoot
}

function Get-SafeInstallPaths {
    param(
        [string]$UserProfile = $env:USERPROFILE,
        [string]$LocalAppData = $env:LOCALAPPDATA,
        [string]$CustomFlutterRoot = "",
        [string]$CustomAndroidSdkRoot = "",
        [string]$SafeFallbackBase = ""
    )

    $profileSafe = Test-IsSafePath -Path $UserProfile
    $redirected = -not $profileSafe
    $safeBase = if (-not [string]::IsNullOrWhiteSpace($SafeFallbackBase)) {
        $SafeFallbackBase
    } elseif ($redirected) {
        Get-SafeFallbackRoot -PreferredRoot "C:\src"
    } else {
        "C:\src"
    }

    $flutterRoot = if (-not [string]::IsNullOrWhiteSpace($CustomFlutterRoot)) {
        $CustomFlutterRoot
    } elseif ($profileSafe) {
        Join-Path $UserProfile "develop"
    } else {
        $safeBase
    }

    $sdkRoot = if (-not [string]::IsNullOrWhiteSpace($CustomAndroidSdkRoot)) {
        $CustomAndroidSdkRoot
    } elseif ($profileSafe) {
        Join-Path $LocalAppData "Android\Sdk"
    } else {
        Join-Path $safeBase "Android\Sdk"
    }

    $gradleParent = if ($profileSafe) { $UserProfile } else { $safeBase }
    $gradleUserHome = if ($profileSafe) { $null } else { Join-Path $safeBase ".gradle" }
    $pubCacheDir = if ($profileSafe) { Join-Path $LocalAppData "Pub\Cache" } else { Join-Path $safeBase "Pub\Cache" }
    $pubCacheEnvVar = if ($profileSafe) { $null } else { Join-Path $safeBase "Pub\Cache" }

    return [PSCustomObject]@{
        FlutterRoot    = $flutterRoot
        AndroidSdkRoot = $sdkRoot
        GradleParent   = $gradleParent
        GradleUserHome = $gradleUserHome
        PubCacheDir    = $pubCacheDir
        PubCacheEnvVar = $pubCacheEnvVar
        SafeBase       = $safeBase
        Redirected     = $redirected
    }
}

function Get-RequiredDiskSpaceGB {
    param(
        [long]$ArchiveBytes = 0,
        [double]$MinimumGB = 2
    )
    if ($ArchiveBytes -le 0) {
        return [math]::Ceiling($MinimumGB)
    }
    $estimated = ($ArchiveBytes / 1GB) * 2.5
    return [math]::Ceiling([math]::Max($MinimumGB, $estimated))
}

function Test-DriveDiskSpace {
    param(
        [Parameter(Mandatory = $true)][string]$TargetPath,
        [Parameter(Mandatory = $true)][double]$RequiredGB
    )
    $check = $TargetPath
    while ($check -and -not (Test-Path $check)) {
        $check = Split-Path -Parent $check
    }
    if (-not $check) {
        return [PSCustomObject]@{ Ok = $true; Drive = "?"; FreeGB = 0; RequiredGB = $RequiredGB }
    }

    $qual = try { Split-Path -Path $check -Qualifier } catch { $null }
    if ([string]::IsNullOrWhiteSpace($qual)) {
        return [PSCustomObject]@{ Ok = $true; Drive = "?"; FreeGB = 0; RequiredGB = $RequiredGB }
    }
    $letter = $qual.TrimEnd(':')
    $drive = Get-PSDrive -Name $letter -ErrorAction SilentlyContinue
    if (-not $drive) {
        return [PSCustomObject]@{ Ok = $true; Drive = $letter; FreeGB = 0; RequiredGB = $RequiredGB }
    }

    $freeGB = [math]::Round($drive.Free / 1GB, 1)
    return [PSCustomObject]@{
        Ok         = ($freeGB -ge $RequiredGB)
        Drive      = $letter
        FreeGB     = $freeGB
        RequiredGB = $RequiredGB
    }
}

function Get-LockingProcesses {
    $names = @("adb", "dart", "flutter", "studio64", "Code", "java")
    $found = @()
    foreach ($n in $names) {
        $procs = @(Get-Process -Name $n -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $found += [PSCustomObject]@{
                Name  = $n
                Count = $procs.Count
                Pids  = @($procs | ForEach-Object { $_.Id })
            }
        }
    }
    return $found
}

function Stop-LockingServices {
    # Gracefully stop adb server
    $adb = Get-Command -Name "adb.exe" -ErrorAction SilentlyContinue
    if ($adb) {
        try {
            Invoke-ExternalProcess -FilePath $adb.Source -ArgumentList @("kill-server") -TimeoutSeconds 10 | Out-Null
        } catch { }
    }
    # Gracefully stop gradle daemon if present
    $gradle = Get-Command -Name "gradle.bat" -ErrorAction SilentlyContinue
    if ($gradle) {
        try {
            Invoke-BatchCommand -BatchPath $gradle.Source -ArgumentList @("--stop") -TimeoutSeconds 15 | Out-Null
        } catch { }
    }
    # Stop lingering adb/dart background processes if still running
    foreach ($pName in @("adb", "dart")) {
        Get-Process -Name $pName -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
}

function Get-OsArchitectureInfo {
    $arch = $env:PROCESSOR_ARCHITECTURE
    $is64 = [Environment]::Is64BitOperatingSystem
    $isArm64 = ($arch -eq "ARM64")
    return [PSCustomObject]@{
        Architecture = $arch
        Is64Bit      = $is64
        IsArm64      = $isArm64
    }
}
