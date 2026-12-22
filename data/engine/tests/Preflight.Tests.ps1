#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "lib\Common.ps1")
$preflightPath = Join-Path $repoRoot "lib\Preflight.ps1"
if (Test-Path $preflightPath) { . $preflightPath }

Describe "lib/Preflight.ps1" {
    Context "Get-SafeInstallPaths" {
        It "keeps default paths when UserProfile is clean ASCII without spaces" {
            $paths = Get-SafeInstallPaths -UserProfile "C:\Users\H_H" -LocalAppData "C:\Users\H_H\AppData\Local"
            $paths.FlutterRoot | Should Be "C:\Users\H_H\develop"
            $paths.AndroidSdkRoot | Should Be "C:\Users\H_H\AppData\Local\Android\Sdk"
            $paths.GradleParent | Should Be "C:\Users\H_H"
            $paths.GradleUserHome | Should BeNullOrEmpty
            $paths.Redirected | Should Be $false
        }

        It "redirects Flutter, SDK, and Gradle to C:\src when UserProfile has spaces" {
            $paths = Get-SafeInstallPaths -UserProfile "C:\Users\John Doe" -LocalAppData "C:\Users\John Doe\AppData\Local" -SafeFallbackBase "C:\src"
            $paths.FlutterRoot | Should Be "C:\src"
            $paths.AndroidSdkRoot | Should Be "C:\src\Android\Sdk"
            $paths.GradleParent | Should Be "C:\src"
            $paths.GradleUserHome | Should Be "C:\src\.gradle"
            $paths.PubCacheEnvVar | Should Be "C:\src\Pub\Cache"
            $paths.Redirected | Should Be $true
        }

        It "redirects to C:\src when UserProfile contains Arabic characters" {
            $arabicUser = "C:\Users\" + [char]0x0623 + [char]0x062D + [char]0x0645 + [char]0x062F
            $paths = Get-SafeInstallPaths -UserProfile $arabicUser -LocalAppData "$arabicUser\AppData\Local" -SafeFallbackBase "C:\src"
            $paths.FlutterRoot | Should Be "C:\src"
            $paths.AndroidSdkRoot | Should Be "C:\src\Android\Sdk"
            $paths.GradleUserHome | Should Be "C:\src\.gradle"
            $paths.Redirected | Should Be $true
        }

        It "falls back to C:\Users\Public\FlutterDev when C:\ is not writable for a standard user" {
            Mock Test-DirectoryWritable { return $false }
            $fb = Get-SafeFallbackRoot -PreferredRoot "C:\src"
            $fb | Should Be (Join-Path $env:PUBLIC "FlutterDev")
        }

        It "respects explicit user overrides when they are safe" {
            $paths = Get-SafeInstallPaths -UserProfile "C:\Users\John Doe" -LocalAppData "C:\Users\John Doe\AppData\Local" -CustomFlutterRoot "D:\dev" -CustomAndroidSdkRoot "D:\AndroidSdk"
            $paths.FlutterRoot | Should Be "D:\dev"
            $paths.AndroidSdkRoot | Should Be "D:\AndroidSdk"
        }
    }

    Context "Get-RequiredDiskSpaceGB" {
        It "estimates archive size times 2.5 with a minimum floor" {
            $gb = Get-RequiredDiskSpaceGB -ArchiveBytes (2GB) -MinimumGB 2
            $gb | Should Be 5
            $gbFloor = Get-RequiredDiskSpaceGB -ArchiveBytes (100MB) -MinimumGB 2
            $gbFloor | Should Be 2
        }
    }
}
