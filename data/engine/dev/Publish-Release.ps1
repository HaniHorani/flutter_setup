#Requires -Version 5.1
<#
.SYNOPSIS
    Publishes a clean, runtime-only release commit to the 'main' branch from the current dev branch.

.DESCRIPTION
    Keeps 'main' strictly clean for end-users (and 100% compatible with 'git pull --ff-only origin main'):
      1. Refuses to run on 'main' itself or with uncommitted local changes.
      2. Runs the full Pester test suite (data\engine\tests\Run-AllTests.ps1) as a Quality Gate.
      3. Uses an isolated temporary git worktree on 'main' so your active workspace & data\packages\ are untouched.
      4. Syncs ONLY runtime files (including Install-Flutter.bat, Update-Kit.bat, README.md, data\engine\),
         explicitly excluding dev-only paths:
           - data/engine/tests/
           - data/engine/sandbox/
           - data/engine/dev/
           - docs/
           - .gitattributes (optional dev export rules kept or excluded cleanly)
      5. Runs live runtime verification inside the clean 'main' worktree (PS 5.1 ASCII/syntax check,
         gui.ps1 -VerifyOnly, setup.ps1 -DryRun -Offline -NonInteractive).
      6. Creates a linear fast-forward commit on 'main' (NEVER force-pushes; NEVER pushes automatically).
#>
[CmdletBinding()]
param(
    [string]$RepoRoot = "",
    [string]$TargetBranch = "main",
    [string]$CommitMessage = "",
    [switch]$SkipTests,
    [switch]$SkipRuntimeSmoke,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    # Script lives at <RepoRoot>\data\engine\dev\Publish-Release.ps1
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
}
$RepoRoot = (Resolve-Path -Path $RepoRoot).Path

$script:ReleaseExcludePrefixes = @(
    "data/engine/tests/",
    "data/engine/sandbox/",
    "data/engine/dev/",
    "docs/"
)

$script:ReleaseExcludeExact = @(
    "Publish-Release.ps1",
    ".gitattributes"
)

function Test-IsExcludedReleasePath {
    param([Parameter(Mandatory = $true)][string]$RelativePosixPath)
    $norm = $RelativePosixPath.TrimStart('/').Replace('\', '/')
    foreach ($ex in $script:ReleaseExcludeExact) {
        if ($norm.ToLowerInvariant() -eq $ex.ToLowerInvariant()) { return $true }
    }
    foreach ($pref in $script:ReleaseExcludePrefixes) {
        if ($norm.ToLowerInvariant().StartsWith($pref.ToLowerInvariant())) { return $true }
    }
    return $false
}

function Invoke-GitCapture {
    param(
        [Parameter(Mandatory = $true)][string]$WorkDir,
        [Parameter(Mandatory = $true)][string[]]$ArgsList
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "git.exe"
    $quoted = $ArgsList | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }
    $psi.Arguments = ("-C `"$WorkDir`" " + ($quoted -join " "))
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEnd()
    $err = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    return [PSCustomObject]@{ ExitCode = $p.ExitCode; StdOut = $out; StdErr = $err }
}

function Publish-CleanMainRelease {
    param(
        [Parameter(Mandatory = $true)][string]$RepoRoot,
        [string]$TargetBranch = "main",
        [string]$CommitMessage = "",
        [switch]$SkipTests,
        [switch]$SkipRuntimeSmoke,
        [switch]$DryRun
    )

    Write-Host "[STEP] Preparing clean runtime release to branch '$TargetBranch'..." -ForegroundColor Cyan

    # 1. Validate git repo, source branch, and clean working tree
    $curBranchRes = Invoke-GitCapture -WorkDir $RepoRoot -ArgsList @("rev-parse", "--abbrev-ref", "HEAD")
    if ($curBranchRes.ExitCode -ne 0) { throw "Not a valid git repository: $RepoRoot" }
    $sourceBranch = $curBranchRes.StdOut.Trim()

    if ($sourceBranch -eq $TargetBranch) {
        throw "Already on '$TargetBranch'. Run Publish-Release.ps1 from your development branch (e.g. test_upgrade)."
    }

    $statusRes = Invoke-GitCapture -WorkDir $RepoRoot -ArgsList @("status", "--porcelain")
    if (-not [string]::IsNullOrWhiteSpace($statusRes.StdOut)) {
        throw "Working tree on '$sourceBranch' has uncommitted changes. Commit or stash your edits before publishing."
    }

    $targetCheck = Invoke-GitCapture -WorkDir $RepoRoot -ArgsList @("show-ref", "--verify", "refs/heads/$TargetBranch")
    if ($targetCheck.ExitCode -ne 0) {
        throw "Target branch '$TargetBranch' does not exist locally."
    }

    $srcShaRes = Invoke-GitCapture -WorkDir $RepoRoot -ArgsList @("rev-parse", "--short", "HEAD")
    $srcSha = $srcShaRes.StdOut.Trim()
    Write-Host "[INFO] Source: $sourceBranch ($srcSha) -> Target: $TargetBranch" -ForegroundColor White

    # 2. Quality Gate: run full Pester test suite on source branch
    if (-not $SkipTests) {
        $testRunner = Join-Path $RepoRoot "data\engine\tests\Run-AllTests.ps1"
        if (Test-Path $testRunner) {
            Write-Host "[STEP] Running Quality Gate (Run-AllTests.ps1)..." -ForegroundColor Cyan
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $testRunner
            if ($LASTEXITCODE -ne 0) {
                throw "Quality Gate FAILED (exit code $LASTEXITCODE). Release to '$TargetBranch' aborted."
            }
            Write-Host "[OK] Quality Gate passed." -ForegroundColor Green
        }
    }

    # 3. Compute exact list of runtime files tracked on source branch
    $lsRes = Invoke-GitCapture -WorkDir $RepoRoot -ArgsList @("ls-tree", "-r", "--name-only", "HEAD")
    if ($lsRes.ExitCode -ne 0) { throw "Failed to list files on $sourceBranch." }

    $allTracked = @($lsRes.StdOut -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $runtimeFiles = New-Object System.Collections.Generic.List[string]
    $excludedFiles = New-Object System.Collections.Generic.List[string]
    foreach ($rel in $allTracked) {
        if (Test-IsExcludedReleasePath -RelativePosixPath $rel) {
            $excludedFiles.Add($rel)
        } else {
            $runtimeFiles.Add($rel)
        }
    }

    Write-Host "[INFO] Runtime files to publish: $($runtimeFiles.Count) | Dev-only files excluded: $($excludedFiles.Count)" -ForegroundColor White
    if ($DryRun) {
        Write-Host "[OK] [DRY-RUN] Would publish $($runtimeFiles.Count) runtime files to '$TargetBranch' (excluding $($excludedFiles.Count) dev files)." -ForegroundColor Green
        return [PSCustomObject]@{
            Success       = $true
            Changed       = $false
            DryRun        = $true
            RuntimeCount  = $runtimeFiles.Count
            ExcludedCount = $excludedFiles.Count
            CommitSha     = ""
        }
    }

    # 4. Stage clean runtime snapshot in an isolated temporary git worktree for TargetBranch
    $runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
    $wtDir = Join-Path $env:TEMP ("fsetup_release_$runId")

    $wtAdd = Invoke-GitCapture -WorkDir $RepoRoot -ArgsList @("worktree", "add", $wtDir, $TargetBranch)
    if ($wtAdd.ExitCode -ne 0) {
        throw "Failed to create temporary worktree for '$TargetBranch': $($wtAdd.StdErr)"
    }

    try {
        # Clear all previously tracked files in TargetBranch worktree (removes obsolete legacy files cleanly)
        $wtTrackedRes = Invoke-GitCapture -WorkDir $wtDir -ArgsList @("ls-files")
        $wtTracked = @($wtTrackedRes.StdOut -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        foreach ($oldRel in $wtTracked) {
            $oldFull = Join-Path $wtDir ($oldRel.Replace('/', '\'))
            if (Test-Path $oldFull) {
                Remove-Item -Path $oldFull -Force -ErrorAction SilentlyContinue
            }
        }
        # Clean empty leftover directories (except .git)
        Get-ChildItem -Path $wtDir -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne ".git" } |
            ForEach-Object { Remove-Item -Path $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }

        # Copy ONLY allowed runtime files from RepoRoot into TargetBranch worktree
        foreach ($rel in $runtimeFiles) {
            $winRel = $rel.Replace('/', '\')
            $srcPath = Join-Path $RepoRoot $winRel
            $dstPath = Join-Path $wtDir $winRel
            $dstParent = Split-Path -Parent $dstPath
            if ($dstParent -and -not (Test-Path $dstParent)) {
                New-Item -ItemType Directory -Path $dstParent -Force | Out-Null
            }
            Copy-Item -Path $srcPath -Destination $dstPath -Force
        }

        # Verify zero excluded dev paths exist in worktree
        foreach ($exPref in $script:ReleaseExcludePrefixes) {
            $checkDir = Join-Path $wtDir ($exPref.TrimEnd('/').Replace('/', '\'))
            if (Test-Path $checkDir) {
                throw "Safety check failed: excluded directory '$exPref' was found in release staging!"
            }
        }

        # 5. Live Runtime Smoke Verification inside the clean 'main' worktree
        if (-not $SkipRuntimeSmoke) {
            Write-Host "[STEP] Verifying clean '$TargetBranch' snapshot (ASCII guard, XAML validation, DryRun)..." -ForegroundColor Cyan
            $wtPs1 = @(Get-ChildItem -Path $wtDir -Recurse -Filter "*.ps1" -ErrorAction SilentlyContinue)
            foreach ($f in $wtPs1) {
                $badBytes = @([System.IO.File]::ReadAllBytes($f.FullName) | Where-Object { $_ -gt 127 })
                if ($badBytes.Count -gt 0) {
                    throw "Release smoke check failed: non-ASCII byte found in $($f.Name)"
                }
                $toks = $null; $errs = $null
                [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$toks, [ref]$errs) | Out-Null
                if ($errs.Count -gt 0) {
                    throw "Release smoke check failed: PS 5.1 syntax error in $($f.Name)"
                }
            }

            $wtGui = Join-Path $wtDir "data\engine\gui.ps1"
            if (Test-Path $wtGui) {
                $gOut = & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $wtGui -VerifyOnly 2>&1
                if ($LASTEXITCODE -ne 0 -or (($gOut | Out-String) -notmatch 'WPF_XAML_VALID')) {
                    throw "Release smoke check failed: gui.ps1 -VerifyOnly failed in clean '$TargetBranch' worktree."
                }
            }

            $wtSetup = Join-Path $wtDir "data\engine\setup.ps1"
            if (Test-Path $wtSetup) {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $wtSetup -DryRun -Offline -NonInteractive | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    throw "Release smoke check failed: setup.ps1 -DryRun failed in clean '$TargetBranch' worktree."
                }
            }
            Write-Host "[OK] Clean '$TargetBranch' runtime smoke verification passed." -ForegroundColor Green
        }

        # 6. Stage and commit linearly on TargetBranch
        $addRes = Invoke-GitCapture -WorkDir $wtDir -ArgsList @("add", "-A")
        if ($addRes.ExitCode -ne 0) { throw "git add failed: $($addRes.StdErr)" }

        $diffRes = Invoke-GitCapture -WorkDir $wtDir -ArgsList @("status", "--porcelain")
        if ([string]::IsNullOrWhiteSpace($diffRes.StdOut)) {
            Write-Host "[OK] Branch '$TargetBranch' is already up to date with runtime files from '$sourceBranch' ($srcSha)." -ForegroundColor Green
            return [PSCustomObject]@{
                Success       = $true
                Changed       = $false
                DryRun        = $false
                RuntimeCount  = $runtimeFiles.Count
                ExcludedCount = $excludedFiles.Count
                CommitSha     = (Invoke-GitCapture -WorkDir $wtDir -ArgsList @("rev-parse", "--short", "HEAD")).StdOut.Trim()
            }
        }

        $msg = if (-not [string]::IsNullOrWhiteSpace($CommitMessage)) {
            $CommitMessage
        } else {
            "release: publish clean runtime installer from $sourceBranch ($srcSha)"
        }
        $commitRes = Invoke-GitCapture -WorkDir $wtDir -ArgsList @("commit", "-m", $msg)
        if ($commitRes.ExitCode -ne 0) { throw "git commit failed: $($commitRes.StdErr)" }

        $newSha = (Invoke-GitCapture -WorkDir $wtDir -ArgsList @("rev-parse", "--short", "HEAD")).StdOut.Trim()
        Write-Host "[OK] Published clean commit $newSha to local branch '$TargetBranch' ($($runtimeFiles.Count) runtime files; $($excludedFiles.Count) dev files excluded)." -ForegroundColor Green
        Write-Host "[INFO] Ready to push whenever you want: git push origin $TargetBranch" -ForegroundColor Cyan

        return [PSCustomObject]@{
            Success       = $true
            Changed       = $true
            DryRun        = $false
            RuntimeCount  = $runtimeFiles.Count
            ExcludedCount = $excludedFiles.Count
            CommitSha     = $newSha
        }
    } finally {
        Invoke-GitCapture -WorkDir $RepoRoot -ArgsList @("worktree", "remove", "--force", $wtDir) | Out-Null
        if (Test-Path $wtDir) { Remove-Item -Path $wtDir -Recurse -Force -ErrorAction SilentlyContinue }
        Invoke-GitCapture -WorkDir $RepoRoot -ArgsList @("worktree", "prune") | Out-Null
    }
}

# Execute directly only when run as a script (not when dot-sourced by unit tests)
if ($MyInvocation.InvocationName -ne ".") {
    Publish-CleanMainRelease -RepoRoot $RepoRoot -TargetBranch $TargetBranch -CommitMessage $CommitMessage `
        -SkipTests:$SkipTests -SkipRuntimeSmoke:$SkipRuntimeSmoke -DryRun:$DryRun | Out-Null
}
