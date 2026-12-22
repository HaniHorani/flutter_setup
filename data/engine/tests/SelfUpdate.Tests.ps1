#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot "lib\Common.ps1")
. (Join-Path $repoRoot "components\Git.ps1")
. (Join-Path $repoRoot "lib\SelfUpdate.ps1")

Describe "lib/SelfUpdate.ps1" {
    It "skips safely when directory is not a Git repository" {
        $noGitDir = Join-Path $TestDrive "no_git_repo"
        New-Item -ItemType Directory -Path $noGitDir -Force | Out-Null
        $res = Invoke-InstallerSelfUpdate -RepoRoot $noGitDir
        $res.Status | Should Be "Skipped"
        $res.Updated | Should Be $false
    }

    It "refuses to pull when working tree has uncommitted local changes" {
        $fakeRepo = Join-Path $TestDrive "dirty_repo"
        New-Item -ItemType Directory -Path (Join-Path $fakeRepo ".git") -Force | Out-Null

        Mock Find-GitExecutable { return "C:\Program Files\Git\cmd\git.exe" }
        Mock Invoke-ExternalProcess {
            param($FilePath, $ArgumentList)
            if ($ArgumentList -contains "get-url") { return [PSCustomObject]@{ ExitCode = 0; StdOut = "https://github.com/example/flutter_setup.git"; StdErr = ""; TimedOut = $false } }
            if ($ArgumentList -contains "--porcelain") { return [PSCustomObject]@{ ExitCode = 0; StdOut = " M README.md"; StdErr = ""; TimedOut = $false } }
            return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false }
        }

        $res = Invoke-InstallerSelfUpdate -RepoRoot $fakeRepo
        $res.Status | Should Be "Dirty"
        $res.Updated | Should Be $false
    }

    It "performs fast-forward pull cleanly when origin/main is ahead" {
        $fakeRepo = Join-Path $TestDrive "clean_repo"
        New-Item -ItemType Directory -Path (Join-Path $fakeRepo ".git") -Force | Out-Null
        $script:pulled = $false

        Mock Find-GitExecutable { return "C:\Program Files\Git\cmd\git.exe" }
        Mock Invoke-ExternalProcess {
            param($FilePath, $ArgumentList)
            $joined = ($ArgumentList -join " ")
            if ($joined -match 'get-url') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "https://github.com/example/flutter_setup.git"; StdErr = ""; TimedOut = $false } }
            if ($joined -match '--porcelain') { return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'fetch') { return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-list --count HEAD\.\.origin/main') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "2"; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-list --count origin/main\.\.HEAD') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "0"; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'pull --ff-only') { $script:pulled = $true; return [PSCustomObject]@{ ExitCode = 0; StdOut = "Fast-forward"; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-parse HEAD') {
                $sha = if ($script:pulled) { "2222222bbbbbbb" } else { "1111111aaaaaaa" }
                return [PSCustomObject]@{ ExitCode = 0; StdOut = $sha; StdErr = ""; TimedOut = $false }
            }
            if ($joined -match 'rev-parse origin/main') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "2222222bbbbbbb"; StdErr = ""; TimedOut = $false } }
            return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false }
        }

        $res = Invoke-InstallerSelfUpdate -RepoRoot $fakeRepo
        $res.Status | Should Be "Updated"
        $res.Updated | Should Be $true
        $res.Message | Should Match '2222222'
    }

    It "reports UpToDate (never Updated or UpdateAvailable) when local branch is ahead of origin/main" {
        $fakeRepo = Join-Path $TestDrive "ahead_repo"
        New-Item -ItemType Directory -Path (Join-Path $fakeRepo ".git") -Force | Out-Null

        Mock Find-GitExecutable { return "C:\Program Files\Git\cmd\git.exe" }
        Mock Invoke-ExternalProcess {
            param($FilePath, $ArgumentList)
            $joined = ($ArgumentList -join " ")
            if ($joined -match 'get-url') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "https://github.com/example/flutter_setup.git"; StdErr = ""; TimedOut = $false } }
            if ($joined -match '--porcelain') { return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'fetch') { return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-list --count HEAD\.\.origin/main') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "0"; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-list --count origin/main\.\.HEAD') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "3"; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-parse HEAD') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "3333333ccccccc"; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-parse origin/main') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "1111111aaaaaaa"; StdErr = ""; TimedOut = $false } }
            return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false }
        }

        $resCheck = Invoke-InstallerSelfUpdate -RepoRoot $fakeRepo -CheckOnly
        $resCheck.Status | Should Be "UpToDate"
        $resCheck.Updated | Should Be $false

        $resPull = Invoke-InstallerSelfUpdate -RepoRoot $fakeRepo
        $resPull.Status | Should Be "UpToDate"
        $resPull.Updated | Should Be $false
        $resPull.Message | Should Match 'ahead'
    }

    It "passes repo-scoped safe.directory so USB/cross-PC folders never fail with dubious ownership" {
        $fakeRepo = Join-Path $TestDrive "usb_repo"
        New-Item -ItemType Directory -Path (Join-Path $fakeRepo ".git") -Force | Out-Null
        $script:sawSafeDir = $false

        Mock Find-GitExecutable { return "C:\Program Files\Git\cmd\git.exe" }
        Mock Invoke-ExternalProcess {
            param($FilePath, $ArgumentList)
            $joined = ($ArgumentList -join " ")
            if ($joined -match 'safe\.directory=') { $script:sawSafeDir = $true }
            if ($joined -match 'get-url') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "https://github.com/example/flutter_setup.git"; StdErr = ""; TimedOut = $false } }
            if ($joined -match '--porcelain') { return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'fetch') { return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-parse') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "1111111aaaaaaa"; StdErr = ""; TimedOut = $false } }
            return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false }
        }

        $res = Invoke-InstallerSelfUpdate -RepoRoot $fakeRepo
        $res.Status | Should Be "UpToDate"
        $script:sawSafeDir | Should Be $true
    }
}
