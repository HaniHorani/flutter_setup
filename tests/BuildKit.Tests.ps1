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
        It "builds WinRAR pack command with exclusion flags and target archive" {
            $args = Format-WinRARPackArguments -ArchivePath "C:\kit\Android.rar.part" -SourcePath "C:\Sdk" -Exclusions @(".temp", "*.lock")
            $args | Should Match '^a -r -ep1 -m3 -dh -y -ibck -inul'
            $args | Should Match '-x\*\.temp\*'
            $args | Should Match '-x\*\.lock'
            $args | Should Match '"C:\\kit\\Android\.rar\.part"'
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
