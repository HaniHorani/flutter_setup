#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "lib\Common.ps1")
$dlPath = Join-Path $repoRoot "lib\Download.ps1"
$srcPath = Join-Path $repoRoot "lib\Sources.ps1"
if (Test-Path $dlPath) { . $dlPath }
if (Test-Path $srcPath) { . $srcPath }

Describe "lib/Download.ps1 and lib/Sources.ps1" {
    Context "Test-FileSha256" {
        It "returns true when SHA256 matches and false when it mismatches" {
            $f = Join-Path $TestDrive "sample.txt"
            [System.IO.File]::WriteAllText($f, "hello flutter")
            $expected = (Get-FileHash -Path $f -Algorithm SHA256).Hash

            Test-FileSha256 -FilePath $f -ExpectedHash $expected | Should Be $true
            Test-FileSha256 -FilePath $f -ExpectedHash $expected.ToLowerInvariant() | Should Be $true
            Test-FileSha256 -FilePath $f -ExpectedHash ("0" * 64) | Should Be $false
        }

        It "recovers cleanly from stale oversized .part file when server responds HTTP 416" {
            $dlDir = Join-Path $TestDrive "dl_416_test"
            New-Item -ItemType Directory -Path $dlDir -Force | Out-Null
            $stalePart = Join-Path $dlDir "fresh.bin.part"
            [System.IO.File]::WriteAllText($stalePart, ("STALE_GARBAGE_" * 20))

            Mock Invoke-ExternalProcess {
                return [PSCustomObject]@{ ExitCode = 0; StdOut = "416"; StdErr = ""; TimedOut = $false }
            }
            Mock Invoke-WebRequest {
                param($Uri, $OutFile)
                [System.IO.File]::WriteAllText($OutFile, "CLEAN_FRESH_PAYLOAD")
            }

            $res = Invoke-FileDownload -Url "https://example.com/fresh.bin" -FileName "fresh.bin" -CacheDirectory $dlDir -MaxRetries 1
            $res.Success | Should Be $true
            [System.IO.File]::ReadAllText((Join-Path $dlDir "fresh.bin")) | Should Be "CLEAN_FRESH_PAYLOAD"
        }
    }

    Context "Get-LocalPackageCandidates" {
        It "picks higher semantic version first under Latest strategy (default)" {
            $pkgDir = Join-Path $TestDrive "pkgs"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
            $old = Join-Path $pkgDir "flutter_windows_3.24.0-stable.zip"
            $new = Join-Path $pkgDir "flutter_windows_3.41.6-stable.zip"
            Set-Content -Path $new -Value "new"
            Start-Sleep -Milliseconds 50
            Set-Content -Path $old -Value "old"  # newer mtime, but lower version!

            $cands = @(Get-LocalPackageCandidates -BasePath $pkgDir -Patterns @("flutter*.zip") -Strategy "Latest")
            $cands.Count | Should Be 2
            $cands[0].Name | Should Be "flutter_windows_3.41.6-stable.zip"
        }

        It "picks alphabetically under Alphabetical strategy" {
            $pkgDir = Join-Path $TestDrive "pkgs_alpha"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
            Set-Content -Path (Join-Path $pkgDir "flutter_windows_3.24.0-stable.zip") -Value "a"
            Set-Content -Path (Join-Path $pkgDir "flutter_windows_3.41.6-stable.zip") -Value "b"

            $cands = @(Get-LocalPackageCandidates -BasePath $pkgDir -Patterns @("flutter*.zip") -Strategy "Alphabetical")
            $cands[0].Name | Should Be "flutter_windows_3.24.0-stable.zip"
        }
    }

    Context "Resolve-ComponentSource" {
        It "uses local file immediately when Offline is set" {
            $pkgDir = Join-Path $TestDrive "res_offline"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
            $f = Join-Path $pkgDir "flutter_windows_3.24.0-stable.zip"
            Set-Content -Path $f -Value "zip"

            $res = Resolve-ComponentSource -ComponentName "Flutter" -BasePath $pkgDir -LocalPatterns @("flutter*.zip") -OnlineAvailable $false -Offline
            $res.SourceType | Should Be "Local"
            $res.LocalPath | Should Be $f
            $res.LocalVersion | Should Be "3.24.0"
        }

        It "returns Unavailable when Offline and no local file exists" {
            $pkgDir = Join-Path $TestDrive "res_missing"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null

            $res = Resolve-ComponentSource -ComponentName "Flutter" -BasePath $pkgDir -LocalPatterns @("flutter*.zip") -OnlineAvailable $false -Offline
            $res.SourceType | Should Be "Unavailable"
        }

        It "returns Download when no local file exists and online release info is available" {
            $pkgDir = Join-Path $TestDrive "res_dl"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null

            Mock Get-OnlineReleaseInfo {
                return [PSCustomObject]@{
                    Version  = "3.41.6"
                    Url      = "https://example.com/flutter_windows_3.41.6-stable.zip"
                    FileName = "flutter_windows_3.41.6-stable.zip"
                    Sha256   = "abc123"
                }
            }

            $res = Resolve-ComponentSource -ComponentName "Flutter" -BasePath $pkgDir -LocalPatterns @("flutter*.zip") -OnlineAvailable $true
            $res.SourceType | Should Be "Download"
            $res.OnlineVersion | Should Be "3.41.6"
            $res.DownloadUrl | Should Be "https://example.com/flutter_windows_3.41.6-stable.zip"
        }

        It "flags UpdateAvailable when local archive is older than online release" {
            $pkgDir = Join-Path $TestDrive "res_outdated"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
            $f = Join-Path $pkgDir "flutter_windows_3.24.0-stable.zip"
            Set-Content -Path $f -Value "old"

            Mock Get-OnlineReleaseInfo {
                return [PSCustomObject]@{
                    Version  = "3.41.6"
                    Url      = "https://example.com/flutter_windows_3.41.6-stable.zip"
                    FileName = "flutter_windows_3.41.6-stable.zip"
                    Sha256   = "abc123"
                }
            }

            $res = Resolve-ComponentSource -ComponentName "Flutter" -BasePath $pkgDir -LocalPatterns @("flutter*.zip") -OnlineAvailable $true
            $res.SourceType | Should Be "Local"
            $res.UpdateAvailable | Should Be $true
            $res.LocalVersion | Should Be "3.24.0"
            $res.OnlineVersion | Should Be "3.41.6"
        }

        It "does NOT flag UpdateAvailable when local archive is already up to date" {
            $pkgDir = Join-Path $TestDrive "res_uptodate"
            New-Item -ItemType Directory -Path $pkgDir -Force | Out-Null
            Set-Content -Path (Join-Path $pkgDir "flutter_windows_3.41.6-stable.zip") -Value "cur"

            Mock Get-OnlineReleaseInfo {
                return [PSCustomObject]@{
                    Version  = "3.41.6"
                    Url      = "https://example.com/flutter_windows_3.41.6-stable.zip"
                    FileName = "flutter_windows_3.41.6-stable.zip"
                    Sha256   = "abc123"
                }
            }

            $res = Resolve-ComponentSource -ComponentName "Flutter" -BasePath $pkgDir -LocalPatterns @("flutter*.zip") -OnlineAvailable $true
            $res.SourceType | Should Be "Local"
            $res.UpdateAvailable | Should Be $false
        }
    }
}
