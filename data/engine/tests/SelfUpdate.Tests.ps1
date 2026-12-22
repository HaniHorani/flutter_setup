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

        Mock Find-GitExecutable { return "C:\Program Files\Git\cmd\git.exe" }
        Mock Invoke-ExternalProcess {
            param($FilePath, $ArgumentList)
            $joined = ($ArgumentList -join " ")
            if ($joined -match 'get-url') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "https://github.com/example/flutter_setup.git"; StdErr = ""; TimedOut = $false } }
            if ($joined -match '--porcelain') { return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'fetch') { return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-parse HEAD') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "1111111aaaaaaa"; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'rev-parse origin/main') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "2222222bbbbbbb"; StdErr = ""; TimedOut = $false } }
            if ($joined -match 'pull --ff-only') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "Fast-forward"; StdErr = ""; TimedOut = $false } }
            if ($joined -match '--short HEAD') { return [PSCustomObject]@{ ExitCode = 0; StdOut = "2222222"; StdErr = ""; TimedOut = $false } }
            return [PSCustomObject]@{ ExitCode = 0; StdOut = ""; StdErr = ""; TimedOut = $false }
        }

        $res = Invoke-InstallerSelfUpdate -RepoRoot $fakeRepo
        $res.Status | Should Be "Updated"
        $res.Updated | Should Be $true
        $res.Message | Should Match '2222222'
    }
}
