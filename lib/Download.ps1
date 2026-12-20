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

function Test-InternetConnection {
    param(
        [int]$TimeoutSeconds = 5
    )
    Enable-Tls12
    $urls = @(
        "https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json",
        "https://www.google.com/generate_204"
    )
    foreach ($url in $urls) {
        try {
            $req = [System.Net.HttpWebRequest]::Create($url)
            $req.Method = "HEAD"
            $req.Timeout = $TimeoutSeconds * 1000
            $req.AllowAutoRedirect = $true
            $resp = $req.GetResponse()
            $resp.Close()
            return $true
        } catch {
            continue
        }
    }
    return $false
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
            if (Test-Path $partPath) { Remove-Item -Path $partPath -Force -ErrorAction SilentlyContinue }

            $downloaded = $false
            # Prefer BITS for large files (resumable & proxy-aware)
            $bitsCmd = Get-Command -Name "Start-BitsTransfer" -ErrorAction SilentlyContinue
            if ($bitsCmd) {
                try {
                    Start-BitsTransfer -Source $Url -Destination $partPath -DisplayName "Downloading $FileName" -Priority Foreground -ErrorAction Stop
                    $downloaded = Test-Path $partPath
                } catch {
                    Write-SetupLog -Message "BITS transfer failed ($($_.Exception.Message)); falling back to HTTP client." -Level WARN
                }
            }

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
            if (Test-Path $partPath) { Remove-Item -Path $partPath -Force -ErrorAction SilentlyContinue }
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
