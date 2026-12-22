#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "lib\Common.ps1")
$archivePath = Join-Path $repoRoot "lib\Archive.ps1"
if (Test-Path $archivePath) { . $archivePath }

Describe "lib/Archive.ps1" {
    Context "Get-ArchiveExtension" {
        It "detects .tar.gz, .rar, .zip, and .7z accurately" {
            Get-ArchiveExtension -ArchivePath "C:\pkg\flutter_3.41.6.tar.gz" | Should Be ".tar.gz"
            Get-ArchiveExtension -ArchivePath "C:\pkg\Android.RAR" | Should Be ".rar"
            Get-ArchiveExtension -ArchivePath "C:\pkg\flutter.zip" | Should Be ".zip"
            Get-ArchiveExtension -ArchivePath "C:\pkg\sdk.7z" | Should Be ".7z"
        }
    }

    Context "Find-ExtractorTool priority chain (WinRAR-first, no Expand-Archive or tar.exe)" {
        It "prefers installed WinRAR.exe over 7-Zip and UnRAR" {
            Mock Get-WinRARExecutable { return "C:\Program Files\WinRAR\WinRAR.exe" }
            Mock Get-SevenZipExecutable { return "C:\Program Files\7-Zip\7z.exe" }
            Mock Get-PortableUnRARExecutable { return "C:\Tools\UnRAR.exe" }

            $tool = Find-ExtractorTool -ArchiveExtension ".rar"
            $tool.Type | Should Be "WinRAR"
            $tool.Path | Should Be "C:\Program Files\WinRAR\WinRAR.exe"
        }

        It "falls back to 7-Zip when WinRAR is missing" {
            Mock Get-WinRARExecutable { return $null }
            Mock Get-SevenZipExecutable { return "C:\Program Files\7-Zip\7z.exe" }
            Mock Get-PortableUnRARExecutable { return $null }

            $tool = Find-ExtractorTool -ArchiveExtension ".zip"
            $tool.Type | Should Be "SevenZip"
            $tool.Path | Should Be "C:\Program Files\7-Zip\7z.exe"
        }

        It "uses portable UnRAR.exe for .rar when WinRAR and 7-Zip are missing" {
            Mock Get-WinRARExecutable { return $null }
            Mock Get-SevenZipExecutable { return $null }
            Mock Get-PortableUnRARExecutable { return "C:\Users\Test\AppData\Local\FlutterSetup\tools\UnRAR.exe" }

            $tool = Find-ExtractorTool -ArchiveExtension ".rar"
            $tool.Type | Should Be "UnRAR"
        }

        It "does NOT use UnRAR.exe for .zip archives" {
            Mock Get-WinRARExecutable { return $null }
            Mock Get-SevenZipExecutable { return $null }
            Mock Get-PortableUnRARExecutable { return "C:\Users\Test\AppData\Local\FlutterSetup\tools\UnRAR.exe" }

            $tool = Find-ExtractorTool -ArchiveExtension ".zip"
            $tool | Should BeNullOrEmpty
        }

        It "returns null when no supported extractor is available (never Expand-Archive or tar.exe)" {
            Mock Get-WinRARExecutable { return $null }
            Mock Get-SevenZipExecutable { return $null }
            Mock Get-PortableUnRARExecutable { return $null }

            $tool = Find-ExtractorTool -ArchiveExtension ".zip"
            $tool | Should BeNullOrEmpty
        }
    }

    Context "Expand-ArchiveAtomic" {
        It "stages extraction, checks marker file, and atomically replaces destination" {
            $dest = Join-Path $TestDrive "target_flutter"
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
            Set-Content -Path (Join-Path $dest "old_file.txt") -Value "old"

            Mock Invoke-ExtractorCommand {
                param($Extractor, $ArchivePath, $DestinationPath, $ErrorLogPath)
                $binDir = Join-Path $DestinationPath "flutter\bin"
                New-Item -ItemType Directory -Path $binDir -Force | Out-Null
                Set-Content -Path (Join-Path $binDir "flutter.bat") -Value "@echo off"
                return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = "" }
            }

            $fakeExtractor = [PSCustomObject]@{ Type = "WinRAR"; Path = "C:\Program Files\WinRAR\WinRAR.exe" }
            $res = Expand-ArchiveAtomic -ArchivePath "C:\fake\flutter.zip" -DestinationPath $dest -Extractor $fakeExtractor -ExpectedMarkerRelativePath "flutter\bin\flutter.bat" -ReplaceTarget

            $res.Success | Should Be $true
            Test-Path (Join-Path $dest "flutter\bin\flutter.bat") | Should Be $true
            Test-Path (Join-Path $dest "old_file.txt") | Should Be $false
        }

        It "restores previous destination intact when marker verification fails" {
            $dest = Join-Path $TestDrive "target_flutter_fail"
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
            Set-Content -Path (Join-Path $dest "precious_old.txt") -Value "keep_me"

            Mock Invoke-ExtractorCommand {
                param($Extractor, $ArchivePath, $DestinationPath, $ErrorLogPath)
                # Simulates WinRAR exiting 0 without writing the expected marker
                return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = "" }
            }

            $fakeExtractor = [PSCustomObject]@{ Type = "WinRAR"; Path = "C:\Program Files\WinRAR\WinRAR.exe" }
            $res = Expand-ArchiveAtomic -ArchivePath "C:\fake\broken.zip" -DestinationPath $dest -Extractor $fakeExtractor -ExpectedMarkerRelativePath "flutter\bin\flutter.bat" -ReplaceTarget

            $res.Success | Should Be $false
            Test-Path (Join-Path $dest "precious_old.txt") | Should Be $true
        }

        It "stages MergeIntoDestination inside TEMP so non-admin %USERPROFILE% extraction never touches C:\Users\" {
            $dest = Join-Path $TestDrive "simulated_userprofile"
            New-Item -ItemType Directory -Path $dest -Force | Out-Null
            Set-Content -Path (Join-Path $dest "user_keep.txt") -Value "keep"

            $script:CapturedStage = ""
            Mock Invoke-ExtractorCommand {
                param($Extractor, $ArchivePath, $DestinationPath, $ErrorLogPath)
                $script:CapturedStage = $DestinationPath
                $gDir = Join-Path $DestinationPath ".gradle\caches"
                New-Item -ItemType Directory -Path $gDir -Force | Out-Null
                Set-Content -Path (Join-Path $gDir "ok.bin") -Value "ok"
                return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = "" }
            }

            $fakeExtractor = [PSCustomObject]@{ Type = "WinRAR"; Path = "C:\Program Files\WinRAR\WinRAR.exe" }
            $res = Expand-ArchiveAtomic -ArchivePath "C:\fake\.gradle.rar" -DestinationPath $dest -Extractor $fakeExtractor -ExpectedMarkerRelativePath ".gradle\caches" -MergeIntoDestination

            $res.Success | Should Be $true
            $script:CapturedStage.StartsWith($env:TEMP) | Should Be $true
            Test-Path (Join-Path $dest ".gradle\caches\ok.bin") | Should Be $true
            Test-Path (Join-Path $dest "user_keep.txt") | Should Be $true
        }
    }

    Context "WinRAR error log filtering & exit code descriptions" {
        It "strips unregistered -ilog notices and maps exit codes to readable descriptions" {
            $fakeErr = Join-Path $TestDrive "wr.log"
            Set-Content -Path $fakeErr -Value "12/22/2026 -ilog: registered version only"
            Get-WinRARErrorLogSummary -ErrorLogPath $fakeErr | Should Be ""
            Get-WinRARExitCodeMeaning -ExitCode 13 | Should Match "Corrupt"
            Get-WinRARExitCodeMeaning -ExitCode 255 | Should Match "locked"
        }
    }
}
