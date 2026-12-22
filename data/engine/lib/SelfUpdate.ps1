#Requires -Version 5.1
<#
.SYNOPSIS
    Safe, fast self-updater for the installer engine via 'git pull --ff-only'.
    Never touches data\packages\ (ignored by .gitignore), never creates merge conflicts,
    and silently skips when offline, missing .git, missing git.exe, or dirty working tree.
#>

function Invoke-InstallerSelfUpdate {
    param(
        [Parameter(Mandatory = $true)][string]$RepoRoot,
        [string]$Branch = "main",
        [int]$TimeoutSeconds = 10,
        [switch]$CheckOnly
    )

    if (-not (Test-Path (Join-Path $RepoRoot ".git"))) {
        return [PSCustomObject]@{ Status = "Skipped"; Updated = $false; Message = "Not a Git repository (.git folder missing)." }
    }

    $gitExe = Find-GitExecutable
    if (-not $gitExe) {
        return [PSCustomObject]@{ Status = "Skipped"; Updated = $false; Message = "Git is not installed yet." }
    }

    # Scope safe.directory ONLY to this repository path so USB flash drives (FAT32/exFAT)
    # and folders copied from another Windows user never fail with Git 'dubious ownership' (exit 128)
    $safeRepo = $RepoRoot.TrimEnd('\').Replace('\', '/')
    $gitBaseArgs = @("-c", "safe.directory=$safeRepo", "-C", $RepoRoot)

    # Verify remote 'origin' exists
    $rem = Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("remote", "get-url", "origin")) -TimeoutSeconds 5
    if ($rem.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($rem.StdOut)) {
        return [PSCustomObject]@{ Status = "Skipped"; Updated = $false; Message = "No 'origin' remote configured." }
    }

    # Refuse to pull if working tree has local uncommitted changes (never risk data loss or conflicts)
    $st = Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("status", "--porcelain")) -TimeoutSeconds 5
    if ($st.ExitCode -ne 0) {
        return [PSCustomObject]@{ Status = "Error"; Updated = $false; Message = "Could not inspect git status." }
    }
    if (-not [string]::IsNullOrWhiteSpace($st.StdOut)) {
        return [PSCustomObject]@{ Status = "Dirty"; Updated = $false; Message = "Local uncommitted changes detected - skipped auto-update to keep your edits safe." }
    }

    # Fast non-interactive fetch of target branch (never hang on credential prompts)
    $oldPrompt = $env:GIT_TERMINAL_PROMPT
    $env:GIT_TERMINAL_PROMPT = "0"
    try {
        $fetch = Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("-c", "credential.interactive=never", "fetch", "origin", $Branch, "--quiet")) -TimeoutSeconds $TimeoutSeconds
    } finally {
        $env:GIT_TERMINAL_PROMPT = $oldPrompt
    }
    if ($fetch.ExitCode -ne 0 -or $fetch.TimedOut) {
        return [PSCustomObject]@{ Status = "Offline"; Updated = $false; Message = "Could not reach origin/$Branch (offline or timeout)." }
    }

    $localHead = (Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("rev-parse", "HEAD")) -TimeoutSeconds 5).StdOut.Trim()
    $remoteHead = (Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("rev-parse", "origin/$Branch")) -TimeoutSeconds 5).StdOut.Trim()
    $shortLocal = $localHead.Substring(0, [Math]::Min(7, $localHead.Length))
    if ([string]::IsNullOrWhiteSpace($remoteHead) -or ($localHead -eq $remoteHead)) {
        return [PSCustomObject]@{ Status = "UpToDate"; Updated = $false; Message = "Installer is already up to date ($shortLocal)." }
    }

    # Check true commit distance so being ahead of origin/main NEVER falsely reports UpdateAvailable or Updated!
    $behindRaw = (Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("rev-list", "--count", "HEAD..origin/$Branch")) -TimeoutSeconds 5).StdOut.Trim()
    $aheadRaw = (Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("rev-list", "--count", "origin/$Branch..HEAD")) -TimeoutSeconds 5).StdOut.Trim()
    $behind = 0; $ahead = 0
    [void][int]::TryParse($behindRaw, [ref]$behind)
    [void][int]::TryParse($aheadRaw, [ref]$ahead)

    if ($behind -eq 0) {
        if ($ahead -gt 0) {
            return [PSCustomObject]@{ Status = "UpToDate"; Updated = $false; Message = "Installer is already up to date ($shortLocal; local is $ahead commit(s) ahead of origin/$Branch)." }
        }
        return [PSCustomObject]@{ Status = "UpToDate"; Updated = $false; Message = "Installer is already up to date ($shortLocal)." }
    }

    if ($CheckOnly) {
        $shortRemote = $remoteHead.Substring(0, [Math]::Min(7, $remoteHead.Length))
        return [PSCustomObject]@{ Status = "UpdateAvailable"; Updated = $false; Message = "New installer update available ($behind commit(s) behind origin/$Branch, $shortRemote)." }
    }

    $oldPrompt2 = $env:GIT_TERMINAL_PROMPT
    $env:GIT_TERMINAL_PROMPT = "0"
    try {
        $pull = Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("-c", "credential.interactive=never", "pull", "--ff-only", "origin", $Branch)) -TimeoutSeconds $TimeoutSeconds
    } finally {
        $env:GIT_TERMINAL_PROMPT = $oldPrompt2
    }
    if ($pull.ExitCode -ne 0) {
        return [PSCustomObject]@{ Status = "Error"; Updated = $false; Message = "Fast-forward update failed (branches diverged). Run git pull manually." }
    }

    $newFullHead = (Invoke-ExternalProcess -FilePath $gitExe -ArgumentList ($gitBaseArgs + @("rev-parse", "HEAD")) -TimeoutSeconds 5).StdOut.Trim()
    if ($newFullHead -eq $localHead) {
        return [PSCustomObject]@{ Status = "UpToDate"; Updated = $false; Message = "Installer is already up to date ($shortLocal)." }
    }

    $newHead = $newFullHead.Substring(0, [Math]::Min(7, $newFullHead.Length))
    return [PSCustomObject]@{ Status = "Updated"; Updated = $true; Message = "Installer updated to commit $newHead from origin/$Branch! Restart to apply." }
}
