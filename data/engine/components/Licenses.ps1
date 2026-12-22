#Requires -Version 5.1
<#
.SYNOPSIS
    Android SDK licenses auto-acceptance component.
    Defers Java/JBR lookup to Install() so clean machines (where Android Studio
    is installed earlier in Stage 2) succeed instead of skipping in Stage 1.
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
                return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $null; Detail = "Android SDK not found yet" }
            }
            $licDir = Join-Path $sdkRoot "licenses"
            if (Test-Path (Join-Path $licDir "android-sdk-license")) {
                return [PSCustomObject]@{ State = "Healthy"; Version = $null; Path = $licDir; Detail = "android-sdk-license present" }
            }
            return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $licDir; Detail = "Licenses not accepted yet" }
        }
        Resolve     = {
            param($Ctx)
            # Java/JBR may be installed by AndroidStudio earlier in Stage 2, so queue as Action
            return [PSCustomObject]@{ SourceType = "Action"; NeedsElevation = $false; UpdateAvailable = $false; Reason = "" }
        }
        Install     = {
            param($Ctx, $Source)
            $flutterBat = Join-Path $Ctx.Paths.FlutterRoot "flutter\bin\flutter.bat"
            $javaHome = Find-JavaHomeForAndroid
            if (-not $javaHome) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "Java / Android Studio JBR not found (required to accept licenses)." }
            }
            $env:JAVA_HOME = $javaHome

            if (-not (Test-Path $flutterBat)) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "flutter.bat not found." }
            }

            $inner = 'powershell -NoProfile -Command "1..20 | ForEach-Object { ''y'' }" | "' + $flutterBat + '" doctor --android-licenses'
            $r = Invoke-ExternalProcess -FilePath "cmd.exe" -RawArguments "/s /c `"$inner`"" -TimeoutSeconds 120
            $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot
            $licPath = if ($sdkRoot) { Join-Path $sdkRoot "licenses" } else { $null }
            $ok = ($r.ExitCode -eq 0) -or ($licPath -and (Test-Path (Join-Path $licPath "android-sdk-license")))
            $errMsg = if ($ok) { "" } else { $r.StdErr }
            return [PSCustomObject]@{ Success = $ok; Path = $licPath; Error = $errMsg }
        }
        ApplyEnv    = { param($Ctx, $InstallPath) }
        Verify      = {
            param($Ctx)
            $sdkRoot = Find-AndroidSdkRoot -BaseSdkPath $Ctx.Paths.AndroidSdkRoot
            $licPath = if ($sdkRoot) { Join-Path $sdkRoot "licenses" } else { $null }
            $ok = ($null -ne $licPath) -and (Test-Path (Join-Path $licPath "android-sdk-license"))
            return [PSCustomObject]@{ Success = $ok; Version = $null; Path = $licPath }
        }
    }
}
