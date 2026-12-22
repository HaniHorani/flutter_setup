#Requires -Version 5.1

$engineRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $engineRoot "dev\Publish-Release.ps1")

Describe "dev/Publish-Release.ps1" {
    Context "Test-IsExcludedReleasePath" {
        It "excludes tests, sandbox, dev, and docs while keeping runtime and Update-Kit files" {
            Test-IsExcludedReleasePath -RelativePosixPath "data/engine/tests/Run-AllTests.ps1" | Should Be $true
            Test-IsExcludedReleasePath -RelativePosixPath "data/engine/sandbox/clean-machine.wsb" | Should Be $true
            Test-IsExcludedReleasePath -RelativePosixPath "data/engine/dev/Publish-Release.ps1" | Should Be $true
            Test-IsExcludedReleasePath -RelativePosixPath "docs/superpowers/specs/design.md" | Should Be $true

            Test-IsExcludedReleasePath -RelativePosixPath "Install-Flutter.bat" | Should Be $false
            Test-IsExcludedReleasePath -RelativePosixPath "Update-Kit.bat" | Should Be $false
            Test-IsExcludedReleasePath -RelativePosixPath "README.md" | Should Be $false
            Test-IsExcludedReleasePath -RelativePosixPath "data/engine/setup.ps1" | Should Be $false
            Test-IsExcludedReleasePath -RelativePosixPath "data/engine/build-kit.ps1" | Should Be $false
            Test-IsExcludedReleasePath -RelativePosixPath "data/engine/gui.ps1" | Should Be $false
        }
    }

    Context "Publish-CleanMainRelease (isolated git repository)" {
        It "publishes runtime-only linear commit to main, strips dev/legacy files, and is idempotent" {
            $tmpRepo = Join-Path $TestDrive "release_repo"
            New-Item -ItemType Directory -Path $tmpRepo -Force | Out-Null

            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("init") | Out-Null
            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("config", "user.email", "qa@kerneltech.local") | Out-Null
            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("config", "user.name", "QA") | Out-Null
            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("checkout", "-b", "main") | Out-Null

            # Initial legacy main commit with obsolete run.bat, RM.md, and non-ASCII filename
            "legacy" | Out-File (Join-Path $tmpRepo "run.bat") -Encoding ascii
            "legacy" | Out-File (Join-Path $tmpRepo "RM.md") -Encoding ascii
            $arabicLegacy = Join-Path $tmpRepo (([char]0x0635) + ([char]0x0648) + ([char]0x0631) + ([char]0x0629) + ".png")
            "legacy" | Out-File $arabicLegacy -Encoding ascii
            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("add", "-A") | Out-Null
            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("commit", "-m", "legacy main") | Out-Null
            $oldMainSha = (Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("rev-parse", "main")).StdOut.Trim()

            # Create dev branch with runtime + Update-Kit + dev-only files
            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("checkout", "-b", "test_upgrade") | Out-Null
            Remove-Item (Join-Path $tmpRepo "run.bat"), (Join-Path $tmpRepo "RM.md"), $arabicLegacy -Force
            foreach ($dir in @("data\engine\tests", "data\engine\sandbox", "data\engine\dev", "docs\superpowers")) {
                New-Item -ItemType Directory -Path (Join-Path $tmpRepo $dir) -Force | Out-Null
            }
            "@echo off" | Out-File (Join-Path $tmpRepo "Install-Flutter.bat") -Encoding ascii
            "@echo off" | Out-File (Join-Path $tmpRepo "Update-Kit.bat") -Encoding ascii
            "Write-Host ok" | Out-File (Join-Path $tmpRepo "data\engine\setup.ps1") -Encoding ascii
            "test" | Out-File (Join-Path $tmpRepo "data\engine\tests\Foo.Tests.ps1") -Encoding ascii
            "sbx" | Out-File (Join-Path $tmpRepo "data\engine\sandbox\clean.wsb") -Encoding ascii
            "dev" | Out-File (Join-Path $tmpRepo "data\engine\dev\Publish-Release.ps1") -Encoding ascii
            "doc" | Out-File (Join-Path $tmpRepo "docs\superpowers\spec.md") -Encoding ascii
            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("add", "-A") | Out-Null
            Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("commit", "-m", "dev v2") | Out-Null

            # 1. Publish clean release to main
            $res1 = Publish-CleanMainRelease -RepoRoot $tmpRepo -TargetBranch "main" -SkipTests -SkipRuntimeSmoke
            $res1.Success | Should Be $true
            $res1.Changed | Should Be $true
            $res1.RuntimeCount | Should Be 3
            $res1.ExcludedCount | Should Be 4

            # Verify exact files on main
            $mainFiles = @((Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("ls-tree", "-r", "--name-only", "main")).StdOut -split "`r?`n" | Where-Object { $_ })
            ($mainFiles -contains "Install-Flutter.bat") | Should Be $true
            ($mainFiles -contains "Update-Kit.bat") | Should Be $true
            ($mainFiles -contains "data/engine/setup.ps1") | Should Be $true
            ($mainFiles -contains "run.bat") | Should Be $false
            ($mainFiles -contains "RM.md") | Should Be $false
            ($mainFiles -match '^data/engine/tests/').Count | Should Be 0
            ($mainFiles -match '^data/engine/sandbox/').Count | Should Be 0
            ($mainFiles -match '^data/engine/dev/').Count | Should Be 0
            ($mainFiles -match '^docs/').Count | Should Be 0

            # Verify strictly linear fast-forward ancestry (old main is ancestor of new main!)
            $anc = Invoke-GitCapture -WorkDir $tmpRepo -ArgsList @("merge-base", "--is-ancestor", $oldMainSha, "main")
            $anc.ExitCode | Should Be 0

            # 2. Idempotent second publish produces no duplicate commit
            $res2 = Publish-CleanMainRelease -RepoRoot $tmpRepo -TargetBranch "main" -SkipTests -SkipRuntimeSmoke
            $res2.Success | Should Be $true
            $res2.Changed | Should Be $false

            # 3. Refuses when working tree is dirty
            "dirty" | Out-File (Join-Path $tmpRepo "Install-Flutter.bat") -Append -Encoding ascii
            $threw = $false
            try { Publish-CleanMainRelease -RepoRoot $tmpRepo -TargetBranch "main" -SkipTests -SkipRuntimeSmoke } catch { $threw = $true }
            $threw | Should Be $true
        }
    }
}
