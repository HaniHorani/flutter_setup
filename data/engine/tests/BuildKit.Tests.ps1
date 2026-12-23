#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "lib\Common.ps1")
. (Join-Path $repoRoot "lib\Archive.ps1")
. (Join-Path $repoRoot "lib\Download.ps1")
. (Join-Path $repoRoot "lib\Sources.ps1")
$kbPath = Join-Path $repoRoot "lib\KitBuilder.ps1"
if (Test-Path $kbPath) { . $kbPath }

Describe "lib/KitBuilder.ps1" {
    Context "Get-ArchiveRepackExclusions" {
        It "excludes temporary/download directories for AndroidSdk" {
            $ex = @(Get-ArchiveRepackExclusions -Target "AndroidSdk")
            ($ex -contains ".temp") | Should Be $true
            ($ex -contains ".downloadIntermediates") | Should Be $true
        }

        It "excludes daemon and lock files for Gradle" {
            $ex = @(Get-ArchiveRepackExclusions -Target "Gradle")
            ($ex -contains "daemon") | Should Be $true
            ($ex -contains "*.lock") | Should Be $true
            ($ex -contains "*.lck") | Should Be $true
        }
    }

    Context "Remove-SupersededPackages" {
        It "removes older matching packages while keeping the newest kept file" {
            $dir = Join-Path $TestDrive "kit_clean"
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $old = Join-Path $dir "flutter_windows_3.41.6-stable.zip"
            $new = Join-Path $dir "flutter_windows_3.50.3-stable.zip"
            Set-Content -Path $old -Value "old"
            Set-Content -Path $new -Value "new"

            $removed = @(Remove-SupersededPackages -Directory $dir -Patterns @("flutter*.zip") -KeepFilePath $new)
            $removed.Count | Should Be 1
            Test-Path $old | Should Be $false
            Test-Path $new | Should Be $true
        }

        It "does not delete anything if KeepFilePath does not exist" {
            $dir = Join-Path $TestDrive "kit_keep_safe"
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
            $old = Join-Path $dir "flutter_windows_3.41.6-stable.zip"
            Set-Content -Path $old -Value "old"

            $removed = @(Remove-SupersededPackages -Directory $dir -Patterns @("flutter*.zip") -KeepFilePath (Join-Path $dir "nonexistent.zip"))
            $removed.Count | Should Be 0
            Test-Path $old | Should Be $true
        }
    }

    Context "Format-WinRARPackArguments" {
        It "uses directory-boundary exclusions (never -x*name* substring wildcards that destroy JARs/templates)" {
            $args = Format-WinRARPackArguments -ArchivePath "C:\kit\Android.rar.part" -SourcePath "C:\Sdk" -Exclusions @(".temp", "daemon", "*.lock")
            $args | Should Match '^a -r -ep1 -m3 -dh -y -ibck -inul'
            $args | Should Match '-x\*\\\.temp'
            $args | Should Match '-x\*\\daemon\\\*'
            $args | Should Not Match '-x\*daemon\*'
            $args | Should Not Match '-x\*\.temp\*'
            $args | Should Match '-x\*\.lock'
            $args | Should Match '"C:\\kit\\Android\.rar\.part"'
        }

        It "preserves gradle-daemon-protocol.jar, gradle-native.jar, and AndroidManifest.template while excluding real daemon/.temp folders" {
            $winrar = Get-WinRARExecutable
            if (-not $winrar) { return }
            $src = Join-Path $TestDrive "pack_src"
            $dst = Join-Path $TestDrive "pack_out"
            New-Item -ItemType Directory -Path (Join-Path $src "lib"), (Join-Path $src "daemon"), (Join-Path $src "platforms\android-36\templates"), (Join-Path $src ".temp") -Force | Out-Null
            Set-Content -Path (Join-Path $src "lib\gradle-daemon-protocol-9.5.0.jar") -Value "jar1"
            Set-Content -Path (Join-Path $src "lib\gradle-native-9.5.0.jar") -Value "jar2"
            Set-Content -Path (Join-Path $src "platforms\android-36\templates\AndroidManifest.template") -Value "tpl"
            Set-Content -Path (Join-Path $src "daemon\registry.bin") -Value "junk"
            Set-Content -Path (Join-Path $src ".temp\dl.tmp") -Value "junk"

            $arc = Join-Path $TestDrive "boundary_test.rar"
            $res = Invoke-WinRARRepackAtomic -SourcePath $src -DestinationArchive $arc -Exclusions @("daemon", "native", ".temp", "*.tmp")
            $res.Success | Should Be $true

            $ext = Find-ExtractorTool -ArchiveExtension ".rar"
            $ex = Expand-ArchiveAtomic -ArchivePath $arc -DestinationPath $dst -Extractor $ext -ExpectedMarkerRelativePath "lib\gradle-daemon-protocol-9.5.0.jar" -ReplaceTarget
            $ex.Success | Should Be $true
            Test-Path (Join-Path $dst "lib\gradle-daemon-protocol-9.5.0.jar") | Should Be $true
            Test-Path (Join-Path $dst "lib\gradle-native-9.5.0.jar") | Should Be $true
            Test-Path (Join-Path $dst "platforms\android-36\templates\AndroidManifest.template") | Should Be $true
            Test-Path (Join-Path $dst "daemon\registry.bin") | Should Be $false
            Test-Path (Join-Path $dst ".temp\dl.tmp") | Should Be $false
        }
    }

    Context "Get-GradleWrapperDistName" {
        It "extracts the exact Gradle distribution name from gradle-wrapper.properties" {
            $props = Join-Path $TestDrive "gradle-wrapper.properties"
            Set-Content -Path $props -Value "distributionUrl=https\://services.gradle.org/distributions/gradle-9.5.0-all.zip"
            Get-GradleWrapperDistName -WrapperPropsPath $props | Should Be "gradle-9.5.0-all"
        }
    }
}
