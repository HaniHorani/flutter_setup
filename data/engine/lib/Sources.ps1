#Requires -Version 5.1
<#
.SYNOPSIS
    Local package discovery and dynamic online release metadata resolution.
#>

function Resolve-PackagesDirectory {
    param([Parameter(Mandatory = $true)][string]$EngineRoot)
    $siblingPackages = Join-Path (Split-Path -Parent $EngineRoot) "packages"
    if (Test-Path $siblingPackages) { return $siblingPackages }
    $childPackages = Join-Path $EngineRoot "packages"
    if (Test-Path $childPackages) { return $childPackages }
    return $EngineRoot
}

function Get-LocalPackageCandidates {
    param(
        [Parameter(Mandatory = $true)][string]$BasePath,
        [Parameter(Mandatory = $true)][string[]]$Patterns,
        [ValidateSet("Latest", "Alphabetical")]
        [string]$Strategy = "Latest",
        [string[]]$ExcludePatterns = @()
    )

    $searchDirs = @($BasePath)
    $pkgSubDir = Join-Path $BasePath "packages"
    if (Test-Path $pkgSubDir) { $searchDirs += $pkgSubDir }
    $parentDir = Split-Path -Parent $BasePath
    if ($parentDir) {
        $sibPkgDir = Join-Path $parentDir "packages"
        if (Test-Path $sibPkgDir) { $searchDirs += $sibPkgDir }
    }
    $searchDirs = @($searchDirs | Select-Object -Unique)

    $found = @()
    foreach ($dir in $searchDirs) {
        foreach ($pat in $Patterns) {
            $items = Get-ChildItem -Path $dir -File -Filter $pat -ErrorAction SilentlyContinue
            if ($items) { $found += $items }
        }
    }

    if ($found.Count -eq 0) { return @() }

    # Exclude unwanted patterns (e.g. android-studio* when searching for android*)
    if ($ExcludePatterns.Count -gt 0) {
        $found = @($found | Where-Object {
            $name = $_.Name
            $excluded = $false
            foreach ($ex in $ExcludePatterns) {
                if ($name -like $ex) { $excluded = $true; break }
            }
            -not $excluded
        })
    }

    $unique = @($found | Sort-Object FullName -Unique)
    if ($unique.Count -le 1) { return $unique }

    if ($Strategy -eq "Alphabetical") {
        return @($unique | Sort-Object Name)
    }

    # Latest strategy: sort by semantic version descending (when parseable), then LastWriteTime descending
    $wrapped = $unique | ForEach-Object {
        $ver = Get-ParsedVersionFromName -Name $_.Name
        $parts = if ($ver) { @(ConvertTo-VersionParts -VersionString $ver) } else { @() }
        $v0 = if ($parts.Count -gt 0) { $parts[0] } else { -1 }
        $v1 = if ($parts.Count -gt 1) { $parts[1] } else { -1 }
        $v2 = if ($parts.Count -gt 2) { $parts[2] } else { -1 }
        $v3 = if ($parts.Count -gt 3) { $parts[3] } else { -1 }
        [PSCustomObject]@{
            File = $_
            V0   = $v0
            V1   = $v1
            V2   = $v2
            V3   = $v3
            Time = $_.LastWriteTimeUtc
        }
    }

    $sorted = $wrapped | Sort-Object -Property @{Expression = "V0"; Descending = $true },
                                              @{Expression = "V1"; Descending = $true },
                                              @{Expression = "V2"; Descending = $true },
                                              @{Expression = "V3"; Descending = $true },
                                              @{Expression = "Time"; Descending = $true }
    return @($sorted | ForEach-Object { $_.File })
}

function Invoke-QuickWebString {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [int]$TimeoutSeconds = 5
    )
    Enable-Tls12
    $prev = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSeconds -Headers @{ "User-Agent" = "FlutterSetup/2.0" } -ErrorAction Stop
        return $resp.Content
    } finally {
        $ProgressPreference = $prev
    }
}

function Get-OnlineReleaseInfo {
    param(
        [Parameter(Mandatory = $true)][string]$ComponentName,
        [int]$TimeoutSeconds = 5
    )

    try {
        switch ($ComponentName) {
            "Flutter" {
                $jsonText = Invoke-QuickWebString -Url "https://storage.googleapis.com/flutter_infra_release/releases/releases_windows.json" -TimeoutSeconds $TimeoutSeconds
                $data = $jsonText | ConvertFrom-Json
                $stableHash = $data.current_release.stable
                $rel = $data.releases | Where-Object { $_.hash -eq $stableHash -and $_.channel -eq "stable" } | Select-Object -First 1
                if (-not $rel) { return $null }
                $fullUrl = ($data.base_url.TrimEnd('/')) + "/" + ($rel.archive.TrimStart('/'))
                $fileName = [System.IO.Path]::GetFileName($rel.archive)
                return [PSCustomObject]@{
                    Version  = $rel.version
                    Url      = $fullUrl
                    FileName = $fileName
                    Sha256   = $rel.sha256
                }
            }

            "Git" {
                $jsonText = Invoke-QuickWebString -Url "https://api.github.com/repos/git-for-windows/git/releases/latest" -TimeoutSeconds $TimeoutSeconds
                $rel = $jsonText | ConvertFrom-Json
                $asset = $rel.assets | Where-Object { $_.name -match '^MinGit-[\d\.]+-64-bit\.zip$' } | Select-Object -First 1
                if (-not $asset) { return $null }
                $ver = Get-ParsedVersionFromName -Name $asset.name
                return [PSCustomObject]@{
                    Version  = $ver
                    Url      = $asset.browser_download_url
                    FileName = $asset.name
                    Sha256   = ""
                }
            }

            "AndroidSdk" {
                $xmlText = $null
                foreach ($repoFile in @("repository2-4.xml", "repository2-3.xml")) {
                    try {
                        $xmlText = Invoke-QuickWebString -Url "https://dl.google.com/android/repository/$repoFile" -TimeoutSeconds $TimeoutSeconds
                        if ($xmlText) { break }
                    } catch { continue }
                }
                if (-not $xmlText) { return $null }
                [xml]$xml = $xmlText
                $pkgs = $xml.SelectNodes("//*[local-name()='remotePackage' and @path='cmdline-tools;latest']")
                foreach ($pkg in $pkgs) {
                    $archives = $pkg.SelectNodes(".//*[local-name()='archive']")
                    foreach ($arc in $archives) {
                        $osNode = $arc.SelectSingleNode("./*[local-name()='host-os']")
                        if ($osNode -and $osNode.InnerText -eq "windows") {
                            $urlNode = $arc.SelectSingleNode(".//*[local-name()='complete']/*[local-name()='url']")
                            $shaNode = $arc.SelectSingleNode(".//*[local-name()='complete']/*[local-name()='checksum']")
                            if ($urlNode) {
                                $fileName = $urlNode.InnerText.Trim()
                                $revNode = $pkg.SelectSingleNode("./*[local-name()='revision']/*[local-name()='major']")
                                $ver = if ($revNode) { "$($revNode.InnerText).0" } else { Get-ParsedVersionFromName -Name $fileName }
                                return [PSCustomObject]@{
                                    Version  = $ver
                                    Url      = "https://dl.google.com/android/repository/$fileName"
                                    FileName = $fileName
                                    Sha256   = if ($shaNode -and $shaNode.type -eq "sha-256") { $shaNode.InnerText.Trim() } else { "" }
                                }
                            }
                        }
                    }
                }
                return $null
            }

            "VSCode" {
                try {
                    $metaText = Invoke-QuickWebString -Url "https://update.code.visualstudio.com/api/update/win32-x64-user/stable/latest" -TimeoutSeconds $TimeoutSeconds
                    $meta = $metaText | ConvertFrom-Json
                    if ($meta -and $meta.productVersion -and $meta.url) {
                        return [PSCustomObject]@{
                            Version  = $meta.productVersion
                            Url      = $meta.url
                            FileName = "VSCodeUserSetup-x64-$($meta.productVersion).exe"
                            Sha256   = if ($meta.sha256hash) { $meta.sha256hash } else { "" }
                        }
                    }
                } catch { }
                return [PSCustomObject]@{
                    Version  = $null
                    Url      = "https://code.visualstudio.com/sha/download?build=stable&os=win32-x64-user"
                    FileName = "VSCodeUserSetup-x64-latest.exe"
                    Sha256   = ""
                }
            }

            "WinRAR" {
                $html = Invoke-QuickWebString -Url "https://www.rarlab.com/download.htm" -TimeoutSeconds $TimeoutSeconds
                if ($html -match '(https?://www\.rarlab\.com/rar/winrar-x64-\d+\.exe|/rar/winrar-x64-\d+\.exe)') {
                    $matched = $Matches[1]
                    $fullUrl = if ($matched.StartsWith("http")) { $matched } else { "https://www.rarlab.com$matched" }
                    $fileName = [System.IO.Path]::GetFileName($fullUrl)
                    $ver = if ($fileName -match '(\d)(\d\d)') { "$($Matches[1]).$($Matches[2])" } else { $null }
                    return [PSCustomObject]@{
                        Version  = $ver
                        Url      = $fullUrl
                        FileName = $fileName
                        Sha256   = ""
                    }
                }
                return $null
            }

            "UnRAR" {
                return [PSCustomObject]@{
                    Version  = $null
                    Url      = "https://www.rarlab.com/rar/unrarw64.exe"
                    FileName = "unrarw64.exe"
                    Sha256   = ""
                }
            }

            default {
                return $null
            }
        }
    } catch {
        return $null
    }
}

function Resolve-ComponentSource {
    param(
        [Parameter(Mandatory = $true)][string]$ComponentName,
        [Parameter(Mandatory = $true)][string]$BasePath,
        [Parameter(Mandatory = $true)][string[]]$LocalPatterns,
        [string[]]$ExcludePatterns = @(),
        [ValidateSet("Latest", "Alphabetical")]
        [string]$Strategy = "Latest",
        [bool]$OnlineAvailable = $false,
        [switch]$Offline
    )

    $candidates = @(Get-LocalPackageCandidates -BasePath $BasePath -Patterns $LocalPatterns -Strategy $Strategy -ExcludePatterns $ExcludePatterns)
    $localFile = if ($candidates.Count -gt 0) { $candidates[0] } else { $null }
    $localVersion = if ($localFile) { Get-ParsedVersionFromName -Name $localFile.Name } else { $null }

    $onlineInfo = $null
    if (-not $Offline -and $OnlineAvailable) {
        $onlineInfo = Get-OnlineReleaseInfo -ComponentName $ComponentName
    }

    if ($localFile) {
        $updateAvailable = $false
        if ($onlineInfo -and $onlineInfo.Version -and $localVersion) {
            if ((Compare-SemanticVersion -Left $localVersion -Right $onlineInfo.Version) -lt 0) {
                $updateAvailable = $true
            }
        }

        return [PSCustomObject]@{
            SourceType      = "Local"
            LocalPath       = $localFile.FullName
            LocalFileName   = $localFile.Name
            LocalVersion    = $localVersion
            DownloadUrl     = if ($onlineInfo) { $onlineInfo.Url } else { $null }
            OnlineFileName  = if ($onlineInfo) { $onlineInfo.FileName } else { $null }
            OnlineVersion   = if ($onlineInfo) { $onlineInfo.Version } else { $null }
            Sha256          = if ($onlineInfo) { $onlineInfo.Sha256 } else { "" }
            UpdateAvailable = $updateAvailable
            Reason          = ""
        }
    }

    if ($onlineInfo) {
        return [PSCustomObject]@{
            SourceType      = "Download"
            LocalPath       = $null
            LocalFileName   = $null
            LocalVersion    = $null
            DownloadUrl     = $onlineInfo.Url
            OnlineFileName  = $onlineInfo.FileName
            OnlineVersion   = $onlineInfo.Version
            Sha256          = $onlineInfo.Sha256
            UpdateAvailable = $false
            Reason          = ""
        }
    }

    $reason = if ($Offline) {
        "No local package found and -Offline is enabled."
    } elseif (-not $OnlineAvailable) {
        "No local package found and no internet connection."
    } else {
        "No local package found and no automatic download URL available."
    }

    return [PSCustomObject]@{
        SourceType      = "Unavailable"
        LocalPath       = $null
        LocalFileName   = $null
        LocalVersion    = $null
        DownloadUrl     = $null
        OnlineFileName  = $null
        OnlineVersion   = $null
        Sha256          = ""
        UpdateAvailable = $false
        Reason          = $reason
    }
}
