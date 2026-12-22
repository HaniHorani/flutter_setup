#Requires -Version 5.1
<#
.SYNOPSIS
    Git component (required by Flutter).
    Non-admin first: uses MinGit (local or GitHub latest) in %LOCALAPPDATA%\Programs\MinGit.
    Falls back to full Git-*.exe (requires UAC) only if no MinGit and no internet.
#>

function Find-GitExecutable {
    $cmd = Get-Command -Name "git.exe" -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path $cmd.Source)) { return $cmd.Source }
    $fallbacks = @(
        "C:\src\MinGit\cmd\git.exe",
        "$env:PUBLIC\FlutterDev\MinGit\cmd\git.exe",
        "$env:LOCALAPPDATA\Programs\MinGit\cmd\git.exe",
        "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe",
        "$env:ProgramFiles\Git\cmd\git.exe",
        "${env:ProgramFiles(x86)}\Git\cmd\git.exe"
    )
    foreach ($p in $fallbacks) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

function Get-InstalledGitVersion {
    param([string]$GitExe)
    if (-not $GitExe -or -not (Test-Path $GitExe)) { return $null }
    $r = Invoke-ExternalProcess -FilePath $GitExe -ArgumentList @("--version") -TimeoutSeconds 10
    if ($r.ExitCode -eq 0) {
        return Get-ParsedVersionFromName -Name $r.StdOut
    }
    return $null
}

function New-GitComponent {
    return [PSCustomObject]@{
        Name        = "Git"
        DisplayName = "Git for Windows"
        Required    = $true
        DependsOn   = @()
        Test        = {
            param($Ctx)
            $exe = Find-GitExecutable
            if (-not $exe) {
                return [PSCustomObject]@{ State = "Missing"; Version = $null; Path = $null; Detail = "git.exe not found" }
            }
            $ver = Get-InstalledGitVersion -GitExe $exe
            if (-not $ver) {
                return [PSCustomObject]@{ State = "Broken"; Version = $null; Path = $exe; Detail = "git --version failed" }
            }
            return [PSCustomObject]@{ State = "Healthy"; Version = $ver; Path = (Split-Path -Parent $exe); Detail = "git $ver" }
        }
        Resolve     = {
            param($Ctx)
            # Prefer portable MinGit (zero-admin) first
            $minGit = Resolve-ComponentSource -ComponentName "Git" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @("MinGit*.zip", "PortableGit*.7z.exe") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $Ctx.OnlineAvailable -Offline:$Ctx.Offline

            if ($minGit.SourceType -ne "Unavailable") {
                $minGit | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue $false -Force
                return $minGit
            }

            # Last resort: local full Git-*.exe (requires UAC)
            $fullGit = Resolve-ComponentSource -ComponentName "GitFull" -BasePath $Ctx.ScriptPath `
                -LocalPatterns @("Git-*.exe") `
                -Strategy $Ctx.ArchiveStrategy -OnlineAvailable $false -Offline
            $fullGit | Add-Member -NotePropertyName "NeedsElevation" -NotePropertyValue ($fullGit.SourceType -eq "Local") -Force
            return $fullGit
        }
        Install     = {
            param($Ctx, $Source)
            $filePath = $Source.LocalPath
            if ($Source.SourceType -eq "Download") {
                $dl = Invoke-FileDownload -Url $Source.DownloadUrl -FileName $Source.OnlineFileName -CacheDirectory $Ctx.ScriptPath -ExpectedSha256 $Source.Sha256
                if (-not $dl.Success) { return [PSCustomObject]@{ Success = $false; Path = $null; Error = $dl.Error } }
                $filePath = $dl.FilePath
            }

            $ext = Get-ArchiveExtension -ArchivePath $filePath
            if ($ext -eq ".exe") {
                $elevate = ($Ctx.ElevationType -ne "Full")
                $r = Invoke-ExternalProcess -FilePath $filePath -RawArguments "/VERYSILENT /NORESTART /NOCANCEL /SP-" -Elevate:$elevate -Hidden
                if ($r.UacCancelled) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "UAC cancelled for Git installer." }
                }
                if ($r.ExitCode -ne 0) {
                    return [PSCustomObject]@{ Success = $false; Path = $null; Error = "Git installer exited with code $($r.ExitCode)." }
                }
                $exe = Find-GitExecutable
                $exeDir = if ($exe) { Split-Path -Parent $exe } else { $null }
                return [PSCustomObject]@{ Success = ($null -ne $exe); Path = $exeDir; Error = "" }
            }

            # Extract MinGit zip to SafeBase\MinGit (when user path has spaces/Arabic) or %LOCALAPPDATA%\Programs\MinGit
            $dest = if ($Ctx.Paths -and $Ctx.Paths.Redirected) {
                $base = if ($Ctx.Paths.SafeBase) { $Ctx.Paths.SafeBase } else { "C:\src" }
                Join-Path $base "MinGit"
            } else {
                Join-Path $env:LOCALAPPDATA "Programs\MinGit"
            }
            $extractor = Find-ExtractorTool -ArchiveExtension $ext
            if (-not $extractor) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = "No extractor available for $filePath" }
            }
            $exRes = Expand-ArchiveAtomic -ArchivePath $filePath -DestinationPath $dest -Extractor $extractor -ExpectedMarkerRelativePath "cmd\git.exe" -ReplaceTarget
            if (-not $exRes.Success) {
                return [PSCustomObject]@{ Success = $false; Path = $null; Error = $exRes.Error }
            }
            return [PSCustomObject]@{ Success = $true; Path = (Join-Path $dest "cmd"); Error = "" }
        }
        ApplyEnv    = {
            param($Ctx, $InstallPath)
            if ($InstallPath -and (Test-Path $InstallPath)) {
                Add-RegistryPathEntries -Entries @($InstallPath) -Scope $Ctx.PathScope -RequireExisting | Out-Null
            }
        }
        Verify      = {
            param($Ctx)
            $exe = Find-GitExecutable
            $ver = Get-InstalledGitVersion -GitExe $exe
            $exeDir = if ($exe) { Split-Path -Parent $exe } else { $null }
            return [PSCustomObject]@{ Success = ($null -ne $ver); Version = $ver; Path = $exeDir }
        }
    }
}
