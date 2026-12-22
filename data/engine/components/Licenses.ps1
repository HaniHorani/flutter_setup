#Requires -Version 5.1
<#
.SYNOPSIS
    Android SDK licenses auto-acceptance component.
#>

function New-LicensesComponent {
    return [PSCustomObject]@{
        Name        = "Licenses"
        DisplayName = "Android SDK Licenses"
        Required    = $false
        DependsOn   = @("Flutter", "AndroidSdk")
        Test        = {
            param($Ctx)
            $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot
            if (-not $sdkRoot) {
                return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $null; Detail = "Android SDK not found" }
            }
            $licDir = Join-Path $sdkRoot "licenses"
            if (Test-Path (Join-Path $licDir "android-sdk-license")) {
                return [PSCustomObject]@{ State = "Healthy"; Version = $null; Path = $licDir; Detail = "android-sdk-license present" }
            }
            return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $licDir; Detail = "Licenses not accepted yet" }
        }
        Resolve     = {
            param($Ctx)
            $javaHome = Find-JavaHomeForAndroid
            if (-not $javaHome) {
                return [PSCustomObject]@{ SourceType = "Unavailable"; NeedsElevation = $false; UpdateAvailable = $false; Reason = "Java / Android Studio JBR not found (required by sdkmanager)." }
            }
            return [PSCustomObject]@{ SourceType = "Action"; NeedsElevation = $false; UpdateAvailable = $false; Reason = "" }
        }
        Install     = {
            param($Ctx, $Source)
            $flutterBat = Join-Path $Ctx.Paths.FlutterRoot "flutter\bin\flutter.bat"
            $javaHome = Find-JavaHomeForAndroid
            if ($javaHome) { $env:JAVA_HOME = $javaHome }

            if (-not (Test-Path $flutterBat)) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "flutter.bat not found." }
            }

            # Feed 20 'y' lines to accept all Android SDK licenses non-interactively
            $cmd = 'powershell -NoProfile -Command "1..20 | ForEach-Object { ''y'' }" | "' + $flutterBat + '" doctor --android-licenses'
            $r = Invoke-ExternalProcess -FilePath "cmd.exe" -RawArguments "/c $cmd" -TimeoutSeconds 120
            $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot
            $ok = ($r.ExitCode -eq 0) -or ($sdkRoot -and (Test-Path (Join-Path $sdkRoot "licenses\android-sdk-license")))
            return [PSCustomObject]@{ Success = $ok; Path = (if ($sdkRoot) { Join-Path $sdkRoot "licenses" } else { $null }); Error = if ($ok) { "" } else { $r.StdErr } }
        }
        ApplyEnv    = { param($Ctx, $InstallPath) }
        Verify      = {
            param($Ctx)
            $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot
            $ok = ($sdkRoot -and (Test-Path (Join-Path $sdkRoot "licenses\android-sdk-license")))
            return [PSCustomObject]@{ Success = $ok; Version = $null; Path = (if ($sdkRoot) { Join-Path $sdkRoot "licenses" } else { $null }) }
        }
    }
}
