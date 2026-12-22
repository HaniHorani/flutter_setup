#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
$commonPath = Join-Path $repoRoot "lib\Common.ps1"
if (Test-Path $commonPath) { . $commonPath }

Describe "lib/Common.ps1" {
    Context "Logging" {
        It "writes pure ASCII tags without PS7 unicode escape artifacts" {
            $tempLog = Join-Path $TestDrive "test.log"
            Initialize-SetupLog -LogPath $tempLog
            Write-SetupLog -Message "Flutter installed" -Level OK
            Write-SetupLog -Message "Already present" -Level SKIP
            Write-SetupLog -Message "Slow network" -Level WARN
            Write-SetupLog -Message "Missing file" -Level FAIL

            $content = Get-Content -Path $tempLog -Raw
            $content | Should Match '\[OK\] Flutter installed'
            $content | Should Match '\[SKIP\] Already present'
            $content | Should Match '\[WARN\] Slow network'
            $content | Should Match '\[FAIL\] Missing file'
            $content | Should Not Match 'u\{'
        }
    }

    Context "Test-IsSafePath" {
        It "returns true for clean ASCII path without spaces" {
            Test-IsSafePath -Path "C:\Users\H_H\develop" | Should Be $true
            Test-IsSafePath -Path "C:\src\flutter" | Should Be $true
        }

        It "returns false for path containing spaces" {
            Test-IsSafePath -Path "C:\Users\John Doe\develop" | Should Be $false
        }

        It "returns false for path containing Arabic or non-ASCII characters" {
            $arabic = "C:\Users\" + [char]0x0623 + [char]0x062D + [char]0x0645 + [char]0x062F + "\develop"
            Test-IsSafePath -Path $arabic | Should Be $false
        }

        It "returns false for empty, whitespace, or illegal Windows path characters" {
            Test-IsSafePath -Path "" | Should Be $false
            Test-IsSafePath -Path "   " | Should Be $false
            Test-IsSafePath -Path 'C:\bad"quote' | Should Be $false
            Test-IsSafePath -Path 'C:\bad<path>|x' | Should Be $false
            Test-IsSafePath -Path 'C:\bad*star?q' | Should Be $false
        }
    }

    Context "Test-ValidInstallPath & Normalize-DirectoryPath" {
        It "rejects quotes, illegal chars, semicolons, percent signs, relative paths, reserved names, traversal, secondary colons, protected system dirs, nonexistent drives, and overly long paths" {
            (Test-ValidInstallPath -Path 'C:\bad"quote').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\bad<path>|x').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\src;evil').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\100%dev').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'relative\path').Valid | Should Be $false
            (Test-ValidInstallPath -Path ("C:\" + ("a" * 200))).Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\src\a:b').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\src\CON\flutter').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\src\..\flutter').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\Windows').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\Program Files').Valid | Should Be $false
            (Test-ValidInstallPath -Path 'Z:\nonexistent_qa_drive_999').Valid | Should Be $false
        }

        It "blocks destructive roots for AndroidSdkRoot and detects overlapping Flutter/SDK directories" {
            (Test-ValidInstallPath -Path 'C:\' -DisallowDestructiveRoot).Valid | Should Be $false
            (Test-ValidInstallPath -Path $env:USERPROFILE -DisallowDestructiveRoot).Valid | Should Be $false
            (Test-ValidInstallPath -Path 'C:\src\Android\Sdk' -DisallowDestructiveRoot).Valid | Should Be $true

            (Test-InstallPathsSafeCombination -FlutterRoot 'C:\src' -AndroidSdkRoot 'C:\src').Valid | Should Be $false
            (Test-InstallPathsSafeCombination -FlutterRoot 'C:\src' -AndroidSdkRoot 'C:\src\flutter').Valid | Should Be $false
            (Test-InstallPathsSafeCombination -FlutterRoot 'C:\src\dev' -AndroidSdkRoot 'C:\src').Valid | Should Be $false
            (Test-InstallPathsSafeCombination -FlutterRoot 'C:\src' -AndroidSdkRoot 'C:\src\Android\Sdk').Valid | Should Be $true
        }

        It "accepts clean drive paths and emits a warning for spaces or Arabic" {
            $ok = Test-ValidInstallPath -Path "C:\src\flutter"
            $ok.Valid | Should Be $true
            $ok.Warning | Should Be ""

            $rootOk = Test-ValidInstallPath -Path "C:\"
            $rootOk.Valid | Should Be $true

            $sp = Test-ValidInstallPath -Path "C:\Users\John Doe\dev"
            $sp.Valid | Should Be $true
            $sp.Warning | Should Not BeNullOrEmpty
        }

        It "preserves trailing backslash on drive roots and trims subdirectories cleanly" {
            Normalize-DirectoryPath -Path "C:\" | Should Be "C:\"
            Normalize-DirectoryPath -Path "  D:\\  " | Should Be "D:\"
            Normalize-DirectoryPath -Path "C:\src\flutter\" | Should Be "C:\src\flutter"
            Normalize-DirectoryPath -Path "   " | Should Be ""
        }
    }

    Context "Compare-SemanticVersion" {
        It "compares major, minor, and patch numbers accurately" {
            Compare-SemanticVersion -Left "3.24.0" -Right "3.41.6" | Should Be -1
            Compare-SemanticVersion -Left "3.41.6" -Right "3.24.0" | Should Be 1
            Compare-SemanticVersion -Left "3.41.6" -Right "3.41.6" | Should Be 0
            Compare-SemanticVersion -Left "2.53.0.2" -Right "2.53.0.1" | Should Be 1
            Compare-SemanticVersion -Left "7.20" -Right "7.20.0" | Should Be 0
        }

        It "handles version prefixes and suffixes" {
            Compare-SemanticVersion -Left "v3.41.6-stable" -Right "3.41.6" | Should Be 0
            Compare-SemanticVersion -Left "3.9.0" -Right "3.10.0" | Should Be -1
        }

        It "handles empty strings and single-segment version numbers safely" {
            Compare-SemanticVersion -Left "" -Right "1.0.0" | Should Be -1
            Compare-SemanticVersion -Left "10" -Right "2" | Should Be 1
            Compare-SemanticVersion -Left "abc" -Right "def" | Should Be 0
        }
    }

    Context "Get-ParsedVersionFromName" {
        It "extracts version strings from common installer and archive filenames" {
            Get-ParsedVersionFromName -Name "flutter_windows_3.41.6-stable.zip" | Should Be "3.41.6"
            Get-ParsedVersionFromName -Name "Git-2.53.0.2-64-bit.exe" | Should Be "2.53.0.2"
            Get-ParsedVersionFromName -Name "VSCodeUserSetup-x64-1.114.0.exe" | Should Be "1.114.0"
            Get-ParsedVersionFromName -Name "MinGit-2.49.0-64-bit.zip" | Should Be "2.49.0"
            Get-ParsedVersionFromName -Name "Android.rar" | Should BeNullOrEmpty
        }
    }

    Context "Read-TimedChoice" {
        It "returns default choice immediately when NonInteractive is set" {
            $choice = Read-TimedChoice -Prompt "Use local or download?" -ValidChoices @("L", "D") -DefaultChoice "L" -TimeoutSeconds 10 -NonInteractive
            $choice | Should Be "L"
        }

        It "returns default choice when TimeoutSeconds is 0" {
            $choice = Read-TimedChoice -Prompt "Keep or update?" -ValidChoices @("K", "U") -DefaultChoice "K" -TimeoutSeconds 0
            $choice | Should Be "K"
        }
    }

    Context "Rollback tracker" {
        It "removes only newly registered directories and leaves pre-existing ones untouched" {
            Reset-CreatedPaths
            $preExisting = Join-Path $TestDrive "existing_dir"
            $created = Join-Path $TestDrive "new_dir"
            New-Item -ItemType Directory -Path $preExisting -Force | Out-Null
            Set-Content -Path (Join-Path $preExisting "keep.txt") -Value "safe"

            New-Item -ItemType Directory -Path $created -Force | Out-Null
            Register-CreatedPath -Path $created

            Invoke-SetupRollback

            Test-Path $created | Should Be $false
            Test-Path (Join-Path $preExisting "keep.txt") | Should Be $true
        }
    }

    Context "Get-UserElevationType" {
        It "returns one of Full, Limited, or Default" {
            $elevation = Get-UserElevationType
            @("Full", "Limited", "Default") -contains $elevation | Should Be $true
        }
    }
}
