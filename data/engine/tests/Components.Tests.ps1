#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "lib\Common.ps1")
. (Join-Path $repoRoot "lib\EnvVars.ps1")
. (Join-Path $repoRoot "lib\Archive.ps1")
. (Join-Path $repoRoot "lib\Download.ps1")
. (Join-Path $repoRoot "lib\Sources.ps1")
$preflightPath = Join-Path $repoRoot "lib\Preflight.ps1"
if (Test-Path $preflightPath) { . $preflightPath }

$compDir = Join-Path $repoRoot "components"
if (Test-Path $compDir) {
    Get-ChildItem -Path $compDir -Filter "*.ps1" | Sort-Object Name | ForEach-Object { . $_.FullName }
}

Describe "components/*.ps1" {
    Context "Component Contract" {
        It "exposes all 9 components in exact dependency order with required fields" {
            $all = @(Get-AllSetupComponents)
            $all.Count | Should Be 9
            ($all | ForEach-Object { $_.Name }) -join "," | Should Be "Git,Flutter,AndroidStudio,AndroidSdk,Gradle,PubCache,VSCode,Licenses,Emulator"

            foreach ($c in $all) {
                $c.Name | Should Not BeNullOrEmpty
                $c.DisplayName | Should Not BeNullOrEmpty
                ($c.Test -is [scriptblock]) | Should Be $true
                ($c.Resolve -is [scriptblock]) | Should Be $true
                ($c.Install -is [scriptblock]) | Should Be $true
                ($c.Verify -is [scriptblock]) | Should Be $true
            }
        }
    }

    Context "AndroidSdk root detection (Find-AndroidSdkRoot)" {
        It "finds nested Sdk\platform-tools\adb.exe instead of stopping at outer empty folder" {
            $outer = Join-Path $TestDrive "sdk_outer"
            $nestedPt = Join-Path $outer "Sdk\platform-tools"
            New-Item -ItemType Directory -Path $nestedPt -Force | Out-Null
            Set-Content -Path (Join-Path $nestedPt "adb.exe") -Value "exe"

            $found = Find-AndroidSdkRoot -BaseSdkPath $outer
            $found | Should Be (Join-Path $outer "Sdk")
        }

        It "returns direct root when platform-tools\adb.exe is directly inside" {
            $direct = Join-Path $TestDrive "sdk_direct"
            $pt = Join-Path $direct "platform-tools"
            New-Item -ItemType Directory -Path $pt -Force | Out-Null
            Set-Content -Path (Join-Path $pt "adb.exe") -Value "exe"

            $found = Find-AndroidSdkRoot -BaseSdkPath $direct
            $found | Should Be $direct
        }

        It "returns null when directory exists but has no platform-tools\adb.exe" {
            $empty = Join-Path $TestDrive "sdk_empty"
            New-Item -ItemType Directory -Path $empty -Force | Out-Null

            $found = Find-AndroidSdkRoot -BaseSdkPath $empty
            $found | Should BeNullOrEmpty
        }

        It "reports Broken in Test and False in Verify when platform-tools exists but platforms folder is empty" {
            $halfSdk = Join-Path $TestDrive "sdk_no_platforms"
            New-Item -ItemType Directory -Path (Join-Path $halfSdk "platform-tools") -Force | Out-Null
            Set-Content -Path (Join-Path $halfSdk "platform-tools\adb.exe") -Value "exe"

            $comp = New-AndroidSdkComponent
            $ctx = [PSCustomObject]@{ Paths = [PSCustomObject]@{ AndroidSdkRoot = $halfSdk } }
            (& $comp.Test $ctx).State | Should Be "Broken"
            (& $comp.Verify $ctx).Success | Should Be $false
        }
    }

    Context "AndroidStudio NSIS argument formatting & plugin detection" {
        It "builds NSIS /D argument WITHOUT quotes around the install path" {
            $arg = Format-AndroidStudioSilentArgs -InstallDir "C:\Program Files\Android\Android Studio"
            $arg | Should Be "/S /D=C:\Program Files\Android\Android Studio"
        }

        It "resolves plugins directory from product-info.json dataDirectoryName" {
            $fakeStudio = Join-Path $TestDrive "fake_as"
            New-Item -ItemType Directory -Path $fakeStudio -Force | Out-Null
            Set-Content -Path (Join-Path $fakeStudio "product-info.json") -Value '{"version":"2026.2.2","dataDirectoryName":"AndroidStudio2026.2.2"}'
            $pDir = Get-AndroidStudioPluginsDir -StudioDir $fakeStudio
            $pDir | Should Be (Join-Path $env:APPDATA "Google\AndroidStudio2026.2.2\plugins")
        }
    }

    Context "Emulator system-image selection" {
        It "selects the highest API level system-image present in SDK" {
            $sdk = Join-Path $TestDrive "sdk_emu"
            New-Item -ItemType Directory -Path (Join-Path $sdk "system-images\android-33\google_apis\x86_64") -Force | Out-Null
            New-Item -ItemType Directory -Path (Join-Path $sdk "system-images\android-35\google_apis_playstore\x86_64") -Force | Out-Null

            $img = Find-BestSystemImage -SdkRoot $sdk
            $img | Should Be "system-images;android-35;google_apis_playstore;x86_64"
        }

        It "returns null when no system-images exist" {
            $sdk = Join-Path $TestDrive "sdk_no_emu"
            New-Item -ItemType Directory -Path $sdk -Force | Out-Null

            $img = Find-BestSystemImage -SdkRoot $sdk
            $img | Should BeNullOrEmpty
        }
    }

    Context "Clean-machine Stage 1 Resolve for dependent components (Licenses & Emulator)" {
        It "queues Licenses and Emulator as Action even before SDK/Java exist on a clean PC" {
            $cleanCtx = [PSCustomObject]@{
                ScriptPath = $TestDrive
                Paths      = [PSCustomObject]@{ FlutterRoot = (Join-Path $TestDrive "fl"); AndroidSdkRoot = (Join-Path $TestDrive "sdk") }
                Mode       = "Offline"
                Offline    = $true
            }
            $licComp = New-LicensesComponent
            $emuComp = New-EmulatorComponent
            (& $licComp.Resolve $cleanCtx).SourceType | Should Be "Action"
            (& $emuComp.Resolve $cleanCtx).SourceType | Should Be "Action"
        }
    }

    Context "Flutter version detection from flutter.version.json" {
        It "reads frameworkVersion directly from bin\cache\flutter.version.json without invoking flutter.bat" {
            $fakeFl = Join-Path $TestDrive "fake_flutter"
            $cacheDir = Join-Path $fakeFl "bin\cache"
            New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
            Set-Content -Path (Join-Path $cacheDir "flutter.version.json") -Value '{"frameworkVersion":"3.50.3"}'

            Get-InstalledFlutterVersion -FlutterDir $fakeFl | Should Be "3.50.3"
        }
    }

    Context "VSCode ExtensionsOnly offline resolution (when code.cmd exists without installer)" {
        It "resolves ExtensionsOnly Action from local .vsix even when VSCodeUserSetup*.exe is absent" {
            $pkgDir = Join-Path $TestDrive "vsix_only"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
            Set-Content -Path (Join-Path $pkgDir "Dart-Code.flutter-3.151.vsix") -Value "vsix"

            Mock Find-VSCodeCli { return "C:\Users\Test\AppData\Local\Programs\Microsoft VS Code\bin\code.cmd" }
            $comp = New-VSCodeComponent
            $ctx = [PSCustomObject]@{
                ScriptPath = $pkgDir; ArchiveStrategy = "Latest"; OnlineAvailable = $false; Offline = $true; Force = $false
            }
            $src = & $comp.Resolve $ctx
            $src.SourceType | Should Be "Action"
            $src.ExtensionsOnly | Should Be $true
        }
        It "fails ExtensionsOnly Install and Verify when Dart-Code.flutter extension is still missing" {
            $pkgDir = Join-Path $TestDrive "vsix_fail"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
            Set-Content -Path (Join-Path $pkgDir "Dart-Code.flutter-3.151.vsix") -Value "corrupt_vsix"

            $fakeCli = Join-Path $TestDrive "fake_code_fail.cmd"
            Set-Content -Path $fakeCli -Value "@echo off`r`necho ms-python.python`r`nexit /b 0" -Encoding Ascii

            Mock Find-VSCodeCli { return $fakeCli }
            $comp = New-VSCodeComponent
            $ctx = [PSCustomObject]@{
                ScriptPath = $pkgDir; ArchiveStrategy = "Latest"; OnlineAvailable = $false; Offline = $true; Force = $false; PathScope = "User"
            }
            $src = [PSCustomObject]@{ SourceType = "Action"; ExtensionsOnly = $true; LocalPath = $null }
            (& $comp.Install $ctx $src).Success | Should Be $false
            (& $comp.Verify $ctx).Success | Should Be $false
        }
    }

    Context "Old pre-existing Gradle & Android SDK upgrade/repair detection" {
        It "flags Gradle as Broken when required Gradle 9.5.0 distribution is missing or missing gradle-daemon-protocol JAR" {
            $fakeFlRoot = Join-Path $TestDrive "fl_reqs"
            $utilsDir = Join-Path $fakeFlRoot "flutter\packages\flutter_tools\lib\src\android"
            New-Item -ItemType Directory -Path $utilsDir -Force | Out-Null
            Set-Content -Path (Join-Path $utilsDir "gradle_utils.dart") -Value "const templateDefaultGradleVersion = '9.5.0';"

            # Case 1: Old Gradle 8.x cache (missing 9.5.0)
            $oldGradle = Join-Path $TestDrive "old_gradle\.gradle"
            New-Item -ItemType Directory -Path (Join-Path $oldGradle "caches\modules-2\files-2.1\foo"), (Join-Path $oldGradle "wrapper\dists\gradle-8.3-all\abc") -Force | Out-Null
            $comp = New-GradleComponent
            $ctxOld = [PSCustomObject]@{ Paths = [PSCustomObject]@{ FlutterRoot = $fakeFlRoot; GradleParent = (Join-Path $TestDrive "old_gradle"); GradleUserHome = $null } }
            (& $comp.Test $ctxOld).State | Should Be "Broken"

            # Case 2: Corrupted Gradle 9.5.0 missing gradle-daemon-protocol-9.5.0.jar
            $corruptLib = Join-Path $oldGradle "wrapper\dists\gradle-9.5.0-all\xyz\gradle-9.5.0\lib"
            New-Item -ItemType Directory -Path $corruptLib -Force | Out-Null
            Set-Content -Path (Join-Path $corruptLib "gradle-core-9.5.0.jar") -Value "jar"
            (& $comp.Test $ctxOld).State | Should Be "Broken"

            # Case 3: Complete Gradle 9.5.0 with both gradle-daemon-protocol & gradle-native JARs
            Set-Content -Path (Join-Path $corruptLib "gradle-daemon-protocol-9.5.0.jar") -Value "jar"
            Set-Content -Path (Join-Path $corruptLib "gradle-native-9.5.0.jar") -Value "jar"
            (& $comp.Test $ctxOld).State | Should Be "Healthy"
            (& $comp.Verify $ctxOld).Success | Should Be $true
        }

        It "flags old Android SDK (API 33 only) as Broken when Flutter requires compileSdk 36, and Healthy once upgraded" {
            $fakeFlRoot = Join-Path $TestDrive "fl_sdk_reqs"
            $ktDir = Join-Path $fakeFlRoot "flutter\packages\flutter_tools\gradle\src\main\kotlin"
            New-Item -ItemType Directory -Path $ktDir -Force | Out-Null
            Set-Content -Path (Join-Path $ktDir "FlutterExtension.kt") -Value 'val compileSdkVersion: Int = 36'

            $oldSdk = Join-Path $TestDrive "old_sdk"
            New-Item -ItemType Directory -Path (Join-Path $oldSdk "platform-tools"), (Join-Path $oldSdk "platforms\android-33"), (Join-Path $oldSdk "cmdline-tools\latest\bin"), (Join-Path $oldSdk "build-tools\33.0.0") -Force | Out-Null
            Set-Content -Path (Join-Path $oldSdk "platform-tools\adb.exe") -Value "adb"
            Set-Content -Path (Join-Path $oldSdk "cmdline-tools\latest\bin\sdkmanager.bat") -Value "bat"

            $comp = New-AndroidSdkComponent
            $ctxSdk = [PSCustomObject]@{ Mode = "Offline"; Paths = [PSCustomObject]@{ FlutterRoot = $fakeFlRoot; AndroidSdkRoot = $oldSdk } }
            (& $comp.Test $ctxSdk).State | Should Be "Broken"

            New-Item -ItemType Directory -Path (Join-Path $oldSdk "platforms\android-36") -Force | Out-Null
            (& $comp.Test $ctxSdk).State | Should Be "Healthy"
        }
    }
}
