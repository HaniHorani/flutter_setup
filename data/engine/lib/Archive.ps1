#Requires -Version 5.1
<#
.SYNOPSIS
    Archive extraction engine (WinRAR-first, 7-Zip, portable UnRAR).
    Never uses Expand-Archive or tar.exe (too slow / broken on long paths / no RAR5).
#>

function Get-ArchiveExtension {
    param([Parameter(Mandatory = $true)][string]$ArchivePath)
    $lower = $ArchivePath.ToLowerInvariant()
    if ($lower.EndsWith(".tar.gz")) { return ".tar.gz" }
    return [System.IO.Path]::GetExtension($lower)
}

function Find-ExecutableInPaths {
    param(
        [Parameter(Mandatory = $true)][string]$CommandName,
        [string[]]$FallbackPaths = @()
    )
    $cmd = Get-Command -Name $CommandName -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source -and (Test-Path $cmd.Source)) { return $cmd.Source }
    foreach ($p in $FallbackPaths) {
        if ($p -and (Test-Path $p)) { return $p }
    }
    return $null
}

function Get-WinRARExecutable {
    return Find-ExecutableInPaths -CommandName "WinRAR.exe" -FallbackPaths @(
        "$env:ProgramFiles\WinRAR\WinRAR.exe",
        "${env:ProgramFiles(x86)}\WinRAR\WinRAR.exe"
    )
}

function Get-SevenZipExecutable {
    return Find-ExecutableInPaths -CommandName "7z.exe" -FallbackPaths @(
        "$env:ProgramFiles\7-Zip\7z.exe",
        "${env:ProgramFiles(x86)}\7-Zip\7z.exe"
    )
}

function Get-PortableUnRARExecutable {
    $toolsDir = Join-Path $env:LOCALAPPDATA "FlutterSetup\tools"
    return Find-ExecutableInPaths -CommandName "UnRAR.exe" -FallbackPaths @(
        (Join-Path $toolsDir "UnRAR.exe"),
        "$env:ProgramFiles\WinRAR\UnRAR.exe",
        "${env:ProgramFiles(x86)}\WinRAR\UnRAR.exe"
    )
}

function Get-LocalWinRARInstaller {
    param([Parameter(Mandatory = $true)][string]$BasePath)
    $candidates = @()
    foreach ($pat in @("winrar*.exe", "wrar*.exe")) {
        $found = Get-ChildItem -Path $BasePath -File -Filter $pat -ErrorAction SilentlyContinue
        if ($found) { $candidates += $found }
    }
    if ($candidates.Count -eq 0) { return $null }
    $sorted = $candidates | Sort-Object LastWriteTime -Descending
    return $sorted[0].FullName
}

function Install-WinRARSilent {
    param(
        [Parameter(Mandatory = $true)][string]$InstallerPath,
        [switch]$Elevate
    )
    Write-SetupLog -Message "Installing WinRAR silently from: $InstallerPath" -Level STEP
    $res = Invoke-ExternalProcess -FilePath $InstallerPath -RawArguments "/S" -Elevate:$Elevate -Hidden
    if ($res.UacCancelled) {
        Write-SetupLog -Message "WinRAR installation skipped: UAC was declined." -Level WARN
        return [PSCustomObject]@{ Success = $false; UacCancelled = $true; ExitCode = 1223 }
    }
    $exe = Get-WinRARExecutable
    if ($exe) {
        Write-SetupLog -Message "WinRAR installed successfully: $exe" -Level OK
        return [PSCustomObject]@{ Success = $true; UacCancelled = $false; ExitCode = $res.ExitCode; Path = $exe }
    }
    Write-SetupLog -Message "WinRAR installer exited with code $($res.ExitCode) and WinRAR.exe was not found." -Level WARN
    return [PSCustomObject]@{ Success = $false; UacCancelled = $false; ExitCode = $res.ExitCode }
}

function Find-ExtractorTool {
    param(
        [string]$ArchiveExtension = ".rar"
    )
    $ext = $ArchiveExtension.ToLowerInvariant()

    $winrar = Get-WinRARExecutable
    if ($winrar) {
        return [PSCustomObject]@{ Type = "WinRAR"; Path = $winrar }
    }

    $sevenZip = Get-SevenZipExecutable
    if ($sevenZip) {
        return [PSCustomObject]@{ Type = "SevenZip"; Path = $sevenZip }
    }

    if ($ext -eq ".rar") {
        $unrar = Get-PortableUnRARExecutable
        if ($unrar) {
            return [PSCustomObject]@{ Type = "UnRAR"; Path = $unrar }
        }
    }

    return $null
}

function Get-WinRARErrorLogSummary {
    param([string]$ErrorLogPath)
    if ([string]::IsNullOrWhiteSpace($ErrorLogPath) -or -not (Test-Path $ErrorLogPath)) { return "" }
    try {
        $lines = Get-Content -Path $ErrorLogPath -ErrorAction SilentlyContinue | Select-Object -Last 10
        return ($lines -join " | ")
    } catch {
        return ""
    }
}

function Invoke-ExtractorCommand {
    param(
        [Parameter(Mandatory = $true)][PSCustomObject]$Extractor,
        [Parameter(Mandatory = $true)][string]$ArchivePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [string]$ErrorLogPath = ""
    )

    $destNoTrail = $DestinationPath.TrimEnd('\')
    switch ($Extractor.Type) {
        "WinRAR" {
            # WinRAR syntax: WinRAR.exe x -y -ibck -inul -ilog"<log>" "<archive>" "<dest>\"
            # Note trailing backslash on destination is required by WinRAR; pass raw args to avoid \" escaping issue
            $ilogArg = if ($ErrorLogPath) { "-ilog`"$ErrorLogPath`"" } else { "" }
            $raw = "x -y -ibck -inul $ilogArg `"$ArchivePath`" `"$destNoTrail\`""
            return Invoke-ExternalProcess -FilePath $Extractor.Path -RawArguments $raw
        }
        "SevenZip" {
            $ext = Get-ArchiveExtension -ArchivePath $ArchivePath
            if ($ext -eq ".tar.gz") {
                $tmpTarDir = Join-Path $env:TEMP ("fsetup_targz_" + [guid]::NewGuid().ToString("N"))
                New-Item -ItemType Directory -Path $tmpTarDir -Force | Out-Null
                try {
                    $r1 = Invoke-ExternalProcess -FilePath $Extractor.Path -RawArguments "x `"$ArchivePath`" `"-o$tmpTarDir`" -y"
                    if ($r1.ExitCode -gt 1) { return $r1 }
                    $tarFile = Get-ChildItem -Path $tmpTarDir -File -Filter "*.tar" -ErrorAction SilentlyContinue | Select-Object -First 1
                    if (-not $tarFile) {
                        return [PSCustomObject]@{ ExitCode = 2; StdOut = ""; StdErr = "No .tar payload inside .tar.gz" }
                    }
                    return Invoke-ExternalProcess -FilePath $Extractor.Path -RawArguments "x `"$($tarFile.FullName)`" `"-o$destNoTrail`" -y"
                } finally {
                    Remove-Item -Path $tmpTarDir -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
            $raw = "x `"$ArchivePath`" `"-o$destNoTrail`" -y"
            return Invoke-ExternalProcess -FilePath $Extractor.Path -RawArguments $raw
        }
        "UnRAR" {
            $raw = "x -y -idq `"$ArchivePath`" `"$destNoTrail\`""
            return Invoke-ExternalProcess -FilePath $Extractor.Path -RawArguments $raw
        }
        default {
            return [PSCustomObject]@{ ExitCode = 99; StdOut = ""; StdErr = "Unsupported extractor type: $($Extractor.Type)" }
        }
    }
}

function Expand-ArchiveAtomic {
    <#
    .SYNOPSIS
        Extracts an archive into a staging folder, verifies an expected marker file
        (or non-empty staging directory if no marker provided), and moves/merges to destination.
        If -ReplaceTarget is set and destination already exists, backs it up first and restores on failure.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ArchivePath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [Parameter(Mandatory = $true)][PSCustomObject]$Extractor,
        [string]$ExpectedMarkerRelativePath = "",
        [switch]$ReplaceTarget,
        [switch]$MergeIntoDestination
    )

    $destTrim = $DestinationPath.TrimEnd('\')
    $parentDir = Split-Path -Parent $destTrim
    if ($parentDir -and -not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $runId = [guid]::NewGuid().ToString("N").Substring(0, 8)
    $stagingDir = "$destTrim.staging_$runId"
    $backupDir = "$destTrim.backup_$runId"
    $errLog = Join-Path $env:TEMP ("winrar_err_$runId.log")

    try {
        New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null

        $procRes = Invoke-ExtractorCommand -Extractor $Extractor -ArchivePath $ArchivePath -DestinationPath $stagingDir -ErrorLogPath $errLog
        if ($procRes.ExitCode -lt 0 -or $procRes.ExitCode -gt 1) {
            $detail = Get-WinRARErrorLogSummary -ErrorLogPath $errLog
            if ([string]::IsNullOrWhiteSpace($detail)) { $detail = $procRes.StdErr }
            return [PSCustomObject]@{
                Success  = $false
                ExitCode = $procRes.ExitCode
                Error    = "Extractor ($($Extractor.Type)) failed with exit code $($procRes.ExitCode). $detail".Trim()
            }
        }

        # Verify expected marker inside staging directory
        if (-not [string]::IsNullOrWhiteSpace($ExpectedMarkerRelativePath)) {
            $markerPath = Join-Path $stagingDir $ExpectedMarkerRelativePath
            if (-not (Test-Path $markerPath)) {
                # Also check one level deeper in case archive wrapped contents in a single folder
                $foundNested = Get-ChildItem -Path $stagingDir -Directory -ErrorAction SilentlyContinue |
                    Where-Object { Test-Path (Join-Path $_.FullName $ExpectedMarkerRelativePath) } |
                    Select-Object -First 1
                if (-not $foundNested) {
                    return [PSCustomObject]@{
                        Success  = $false
                        ExitCode = $procRes.ExitCode
                        Error    = "Expected marker '$ExpectedMarkerRelativePath' not found after extraction."
                    }
                }
            }
        } else {
            $items = @(Get-ChildItem -Path $stagingDir -Force -ErrorAction SilentlyContinue)
            if ($items.Count -eq 0) {
                return [PSCustomObject]@{
                    Success  = $false
                    ExitCode = $procRes.ExitCode
                    Error    = "Extraction succeeded but staging directory is empty."
                }
            }
        }

        if ($MergeIntoDestination) {
            if (-not (Test-Path $destTrim)) {
                New-Item -ItemType Directory -Path $destTrim -Force | Out-Null
            }
            # Move top-level extracted items into destination (e.g. .gradle into %USERPROFILE%)
            $stagedItems = @(Get-ChildItem -Path $stagingDir -Force)
            foreach ($item in $stagedItems) {
                $targetItem = Join-Path $destTrim $item.Name
                if (Test-Path $targetItem) {
                    $itemBackup = "$targetItem.backup_$runId"
                    Move-Item -Path $targetItem -Destination $itemBackup -Force
                    try {
                        Move-Item -Path $item.FullName -Destination $targetItem -Force
                        Remove-Item -Path $itemBackup -Recurse -Force -ErrorAction SilentlyContinue
                    } catch {
                        if (-not (Test-Path $targetItem) -and (Test-Path $itemBackup)) {
                            Move-Item -Path $itemBackup -Destination $targetItem -Force -ErrorAction SilentlyContinue
                        }
                        throw
                    }
                } else {
                    Move-Item -Path $item.FullName -Destination $targetItem -Force
                }
            }
        } elseif ($ReplaceTarget) {
            $hadExisting = Test-Path $destTrim
            if ($hadExisting) {
                Move-Item -Path $destTrim -Destination $backupDir -Force
            }
            try {
                Move-Item -Path $stagingDir -Destination $destTrim -Force
                if ($hadExisting -and (Test-Path $backupDir)) {
                    Remove-Item -Path $backupDir -Recurse -Force -ErrorAction SilentlyContinue
                }
            } catch {
                if ($hadExisting -and -not (Test-Path $destTrim) -and (Test-Path $backupDir)) {
                    Move-Item -Path $backupDir -Destination $destTrim -Force -ErrorAction SilentlyContinue
                }
                throw
            }
        } else {
            if (-not (Test-Path $destTrim)) {
                Move-Item -Path $stagingDir -Destination $destTrim -Force
            } else {
                foreach ($item in (Get-ChildItem -Path $stagingDir -Force)) {
                    $targetItem = Join-Path $destTrim $item.Name
                    if (Test-Path $targetItem) {
                        Remove-Item -Path $targetItem -Recurse -Force
                    }
                    Move-Item -Path $item.FullName -Destination $targetItem -Force
                }
            }
        }

        return [PSCustomObject]@{
            Success  = $true
            ExitCode = $procRes.ExitCode
            Error    = ""
        }
    } catch {
        return [PSCustomObject]@{
            Success  = $false
            ExitCode = -1
            Error    = $_.Exception.Message
        }
    } finally {
        if (Test-Path $stagingDir) {
            Remove-Item -Path $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path $errLog) {
            Remove-Item -Path $errLog -Force -ErrorAction SilentlyContinue
        }
    }
}
