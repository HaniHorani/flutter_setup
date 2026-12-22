#Requires -Version 5.1
<#
.SYNOPSIS
    Network connectivity check, resilient file downloads (TLS 1.2 + BITS + IWR),
    SHA256 verification, and auto-caching into the project folder.
#>

function Enable-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {
        # Best effort
    }
}

function Test-UrlHead {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [int]$TimeoutSeconds = 4
    )
    Enable-Tls12
    try {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = "HEAD"
        $req.Timeout = $TimeoutSeconds * 1000
        $req.AllowAutoRedirect = $true
        $resp = $req.GetResponse()
        $resp.Close()
        return $true
    } catch {
        return $false
    }
}

function Test-InternetConnection {
    param(
        [int]$TimeoutSeconds = 4
    )
    if (Test-UrlHead -Url "https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json" -TimeoutSeconds $TimeoutSeconds) {
        return $true
    }
    if (Test-UrlHead -Url "https://github.com" -TimeoutSeconds $TimeoutSeconds) {
        return $true
    }
    return $false
}

function Test-GoogleReachable {
    param(
        [int]$TimeoutSeconds = 4
    )
    return Test-UrlHead -Url "https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json" -TimeoutSeconds $TimeoutSeconds
}

function Test-FileSha256 {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string]$ExpectedHash
    )
    if (-not (Test-Path $FilePath)) { return $false }
    if ([string]::IsNullOrWhiteSpace($ExpectedHash)) { return $true }
    $actual = (Get-FileHash -Path $FilePath -Algorithm SHA256).Hash
    return ($actual.ToLowerInvariant() -eq $ExpectedHash.Trim().ToLowerInvariant())
}

function Invoke-FileDownload {
    <#
    .SYNOPSIS
        Downloads a file to a .part file with 3 retries (BITS preferred, Invoke-WebRequest fallback),
        verifies optional SHA256, and atomically moves into the target directory
        (project folder if writable, else %TEMP%\FlutterSetupCache).
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$FileName,
        [Parameter(Mandatory = $true)][string]$CacheDirectory,
        [string]$ExpectedSha256 = "",
        [int]$MaxRetries = 3
    )

    Enable-Tls12

    $targetDir = $CacheDirectory
    if (-not (Test-DirectoryWritable -Path $targetDir)) {
        $targetDir = Join-Path $env:TEMP "FlutterSetupCache"
        if (-not (Test-Path $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }
        Write-SetupLog -Message "Package folder is read-only; caching download to: $targetDir" -Level WARN
    }

    $finalPath = Join-Path $targetDir $FileName
    $partPath = "$finalPath.part"

    for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
        try {
            Write-SetupLog -Message "Downloading $FileName (attempt $attempt/$MaxRetries)..." -Level STEP

            $downloaded = $false
            # 1. Prefer BITS Foreground for large files (resumable & proxy-aware)
            # Note: BITS overwrites/creates destination cleanly; only run BITS if no partial curl file exists yet
            $hasExistingPart = (Test-Path $partPath) -and ((Get-Item $partPath).Length -gt 0)
            $bitsCmd = Get-Command -Name "Start-BitsTransfer" -ErrorAction SilentlyContinue
            if ($bitsCmd -and -not $hasExistingPart) {
                try {
                    Start-BitsTransfer -Source $Url -Destination $partPath -DisplayName "Downloading $FileName" -Priority Foreground -ErrorAction Stop
                    $downloaded = Test-Path $partPath
                } catch {
                    Write-SetupLog -Message "BITS transfer failed ($($_.Exception.Message)); falling back to resumable curl/HTTP." -Level WARN
                }
            }

            # 2. Resumable curl.exe (-C -) fallback for slow/flaky connections (verifies HTTP 200/206 so HTTP 416 never corrupts!)
            if (-not $downloaded) {
                $curlCmd = Get-Command -Name "curl.exe" -ErrorAction SilentlyContinue
                if ($curlCmd -and $curlCmd.Source) {
                    $cRes = Invoke-ExternalProcess -FilePath $curlCmd.Source -ArgumentList @("-sS", "-fL", "-C", "-", "--connect-timeout", "15", "-w", "%{http_code}", "-o", $partPath, $Url)
                    $httpCode = if ($cRes.StdOut) { $cRes.StdOut.Trim() } else { "" }
                    if ($cRes.ExitCode -eq 0 -and ($httpCode -eq "200" -or $httpCode -eq "206") -and (Test-Path $partPath) -and ((Get-Item $partPath).Length -gt 0)) {
                        $downloaded = $true
                    } elseif ($httpCode -eq "416" -or $cRes.ExitCode -eq 33) {
                        # Stale oversized .part file or server rejected Range header: wipe stale .part and download fresh
                        Write-SetupLog -Message "Stale partial file rejected (HTTP $httpCode); restarting clean download..." -Level WARN
                        Remove-Item -Path $partPath -Force -ErrorAction SilentlyContinue
                    }
                }
            }

            # 3. Last resort: Invoke-WebRequest
            if (-not $downloaded) {
                $prevProgress = $ProgressPreference
                $ProgressPreference = 'SilentlyContinue'
                try {
                    Invoke-WebRequest -Uri $Url -OutFile $partPath -UseBasicParsing -MaximumRedirection 10 -ErrorAction Stop
                } finally {
                    $ProgressPreference = $prevProgress
                }
            }

            if (-not (Test-Path $partPath) -or ((Get-Item $partPath).Length -eq 0)) {
                throw "Downloaded file is empty."
            }

            if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
                if (-not (Test-FileSha256 -FilePath $partPath -ExpectedHash $ExpectedSha256)) {
                    # Corrupt file: delete .part so next retry downloads cleanly from scratch
                    Remove-Item -Path $partPath -Force -ErrorAction SilentlyContinue
                    throw "SHA256 checksum mismatch for $FileName."
                }
                Write-SetupLog -Message "SHA256 verified for $FileName." -Level OK
            }

            if (Test-Path $finalPath) {
                Remove-Item -Path $finalPath -Force -ErrorAction SilentlyContinue
            }
            Move-Item -Path $partPath -Destination $finalPath -Force
            Write-SetupLog -Message "Saved $FileName to: $finalPath" -Level OK

            return [PSCustomObject]@{
                Success  = $true
                FilePath = $finalPath
                Error    = ""
            }
        } catch {
            Write-SetupLog -Message "Download attempt $attempt failed for $FileName : $($_.Exception.Message)" -Level WARN
            # Keep non-empty .part file on network drops so curl -C - can resume on the next attempt!
            if ($attempt -lt $MaxRetries) {
                Start-Sleep -Seconds (2 * $attempt)
            } else {
                return [PSCustomObject]@{
                    Success  = $false
                    FilePath = $null
                    Error    = $_.Exception.Message
                }
            }
        }
    }
}
