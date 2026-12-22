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
}
