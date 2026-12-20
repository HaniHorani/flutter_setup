#Requires -Version 5.1
<#
.SYNOPSIS
    Android Emulator (AVD) creation component (optional).
    Creates a ready-to-use AVD if a local system-image exists in the SDK.
#>

function Find-BestSystemImage {
    param([Parameter(Mandatory = $true)][string]$SdkRoot)
    $sysImgRoot = Join-Path $SdkRoot "system-images"
    if (-not (Test-Path $sysImgRoot)) { return $null }

    $candidates = @()
    foreach ($apiDir in (Get-ChildItem -Path $sysImgRoot -Directory -ErrorAction SilentlyContinue)) {
        $apiNum = 0
        if ($apiDir.Name -match 'android-(\d+)') { $apiNum = [int]$Matches[1] }
        foreach ($tagDir in (Get-ChildItem -Path $apiDir.FullName -Directory -ErrorAction SilentlyContinue)) {
            foreach ($abiDir in (Get-ChildItem -Path $tagDir.FullName -Directory -ErrorAction SilentlyContinue)) {
                $candidates += [PSCustomObject]@{
                    ApiLevel = $apiNum
                    Package  = "system-images;$($apiDir.Name);$($tagDir.Name);$($abiDir.Name)"
                }
            }
        }
    }

    if ($candidates.Count -eq 0) { return $null }
    $best = $candidates | Sort-Object ApiLevel -Descending | Select-Object -First 1
    return $best.Package
}

function Get-ExistingAvdNames {
    $avdDir = Join-Path $env:USERPROFILE ".android\avd"
    if (-not (Test-Path $avdDir)) { return @() }
    return @(Get-ChildItem -Path $avdDir -Filter "*.ini" -File -ErrorAction SilentlyContinue | ForEach-Object { $_.BaseName })
}

function New-EmulatorComponent {
    return [PSCustomObject]@{
        Name        = "Emulator"
        DisplayName = "Android Emulator (AVD)"
        Required    = $false
        DependsOn   = @("AndroidSdk")
        Test        = {
            param($Ctx)
            $avds = @(Get-ExistingAvdNames)
            if ($avds.Count -gt 0) {
                return [PSCustomObject]@{ State = "Healthy"; Version = $null; Path = "$env:USERPROFILE\.android\avd"; Detail = "AVD ready: $($avds -join ', ')" }
            }
            return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = "$env:USERPROFILE\.android\avd"; Detail = "No AVD created yet" }
        }
        Resolve     = {
            param($Ctx)
            $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot
            if (-not $sdkRoot) {
                return [PSCustomObject]@{ SourceType = "Unavailable"; NeedsElevation = $false; UpdateAvailable = $false; Reason = "Android SDK not available." }
            }
            $img = Find-BestSystemImage -SdkRoot $sdkRoot
            if (-not $img) {
                return [PSCustomObject]@{ SourceType = "Unavailable"; NeedsElevation = $false; UpdateAvailable = $false; Reason = "No local system-image found in SDK (skipped to avoid large download)." }
            }
            $avdMgr = Join-Path $sdkRoot "cmdline-tools\latest\bin\avdmanager.bat"
            if (-not (Test-Path $avdMgr)) {
                return [PSCustomObject]@{ SourceType = "Unavailable"; NeedsElevation = $false; UpdateAvailable = $false; Reason = "avdmanager.bat not found in cmdline-tools\latest\bin." }
            }
            return [PSCustomObject]@{ SourceType = "Action"; NeedsElevation = $false; UpdateAvailable = $false; SystemImage = $img; AvdManager = $avdMgr; Reason = "" }
        }
        Install     = {
            param($Ctx, $Source)
            # Check CPU virtualization (best effort warning)
            try {
                $cpu = Get-CimInstance -ClassName Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($cpu -and $cpu.VirtualizationFirmwareEnabled -eq $false) {
                    Write-SetupLog -Message "CPU Virtualization appears disabled in BIOS; emulator may run slowly or fail to boot." -Level WARN
                }
            } catch { }

            $javaHome = Find-JavaHomeForAndroid
            if ($javaHome) { $env:JAVA_HOME = $javaHome }

            $avdName = "Flutter_Pixel_AVD"
            $cmd = "echo no | `"$($Source.AvdManager)`" create avd -n $avdName -k `"$($Source.SystemImage)`" --force"
            $r = Invoke-ExternalProcess -FilePath "cmd.exe" -RawArguments "/c $cmd" -TimeoutSeconds 120
            $avds = @(Get-ExistingAvdNames)
            $ok = ($avds.Count -gt 0)
            return [PSCustomObject]@{ Success = $ok; Path = "$env:USERPROFILE\.android\avd"; Error = if ($ok) { "" } else { "avdmanager failed: $($r.StdErr)" } }
        }
        ApplyEnv    = { param($Ctx, $InstallPath) }
        Verify      = {
            param($Ctx)
            $avds = @(Get-ExistingAvdNames)
            return [PSCustomObject]@{ Success = ($avds.Count -gt 0); Version = $null; Path = "$env:USERPROFILE\.android\avd" }
        }
    }
}
