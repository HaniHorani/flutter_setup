param(
    [ValidateSet("Official", "Offline")]
    [string]$Mode = "Offline",

    [ValidateSet("Latest", "Alphabetical")]
    [string]$ArchiveStrategy = "Alphabetical",

    [ValidateSet("User", "Machine")]
    [string]$PathScope = "User",

    [string]$FlutterRoot = (Join-Path $env:USERPROFILE "develop"),
    [string]$AndroidSdkRoot = (Join-Path $env:LOCALAPPDATA "Android\Sdk"),

    [switch]$NonInteractive,
    [switch]$KeepLog
)

# Self-elevate the script if required
if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')) {

    # script path
    $script = $MyInvocation.MyCommand.Path

    # pass any arguments exactly as provided
    $psArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $script) + $MyInvocation.UnboundArguments

    # start the new process with Admin permissions
    Start-Process -FilePath "powershell.exe" -ArgumentList $psArgs -Verb RunAs

    # stop the current script
    exit
}
# add check for existing flutter installation and back it up
# Set execution policy for current process
# Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process

# Script path and log file
$scriptPath = Split-Path -Parent $MyInvocation.MyCommand.Definition
$logFile = Join-Path $scriptPath "setup_log.txt"
$global:HasError = $false

# Logging function
function Write-Log {
    param(
        [string]$Message,
        [string]$Color = "White",
        [switch]$IsError
    )
    $time = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $entry = "$time - $Message"
    Write-Host $Message -ForegroundColor $Color
    Add-Content -Path $logFile -Value $entry
    if ($IsError) { $global:HasError = $true }
}

# Return full archive extension and correctly detect .tar.gz
function Get-ArchiveExtension {
    param([string]$ArchivePath)

    if ($ArchivePath.ToLower().EndsWith(".tar.gz")) {
        return ".tar.gz"
    }

    return [System.IO.Path]::GetExtension($ArchivePath).ToLower()
}

# Locate a CLI tool from PATH first, then known installation directories
function Find-ToolInPaths {
    param(
        [string]$CommandName,
        [string[]]$FallbackPaths
    )

    $command = Get-Command $CommandName -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    foreach ($path in $FallbackPaths) {
        if (Test-Path $path) {
            return $path
        }
    }

    return $null
}

# Return extraction strategy for a specific archive path
function Get-ExtractionTool {
    param([string]$ArchivePath)

    $extension = Get-ArchiveExtension -ArchivePath $ArchivePath
    $result = @{
        Extension = $extension
        Tool = $null
        Type = $null
    }

    switch ($extension) {
        ".zip" {
            $result.Tool = "PowerShell"
            $result.Type = "PowerShellZip"
        }
        ".rar" {
            $winrar = Find-ToolInPaths -CommandName "rar.exe" -FallbackPaths @(
                "C:\Program Files\WinRAR\rar.exe",
                "C:\Program Files (x86)\WinRAR\rar.exe"
            )

            if ($winrar) {
                $result.Tool = $winrar
                $result.Type = "WinRAR"
            }
        }
        ".7z" {
            $sevenzip = Find-ToolInPaths -CommandName "7z.exe" -FallbackPaths @(
                "C:\Program Files\7-Zip\7z.exe",
                "C:\Program Files (x86)\7-Zip\7z.exe"
            )

            if ($sevenzip) {
                $result.Tool = $sevenzip
                $result.Type = "SevenZip"
            }
        }
        ".tar.gz" {
            $tar = Get-Command "tar.exe" -ErrorAction SilentlyContinue
            if ($tar) {
                $result.Tool = $tar.Source
                $result.Type = "Tar"
            }
            else {
                $sevenzip = Find-ToolInPaths -CommandName "7z.exe" -FallbackPaths @(
                    "C:\Program Files\7-Zip\7z.exe",
                    "C:\Program Files (x86)\7-Zip\7z.exe"
                )

                if ($sevenzip) {
                    $result.Tool = $sevenzip
                    $result.Type = "SevenZipTarGz"
                }
            }
        }
    }

    return $result
}

# Discover archive candidates and return deterministic ordering
function Get-ArchiveCandidates {
    param(
        [string]$BasePath,
        [string[]]$Patterns,
        [ValidateSet("Latest", "Alphabetical")]
        [string]$Strategy = "Alphabetical"
    )

    $candidates = foreach ($pattern in $Patterns) {
        Get-ChildItem -Path $BasePath -File -Filter $pattern -ErrorAction SilentlyContinue
    }

    if (-not $candidates) {
        return @()
    }

    $uniqueCandidates = $candidates | Sort-Object FullName -Unique

    if ($Strategy -eq "Latest") {
        return @($uniqueCandidates | Sort-Object -Property LastWriteTime, Name -Descending)
    }

    return @($uniqueCandidates | Sort-Object Name)
}

function Get-PathKey {
    param([string]$PathValue)

    return $PathValue.Trim().TrimEnd('\\').ToLowerInvariant()
}

# Append entries to PATH safely, deduplicating existing values
function Add-PathEntries {
    param(
        [string[]]$Entries,
        [ValidateSet("User", "Machine")]
        [string]$Scope = "User"
    )

    $currentRawPath = [Environment]::GetEnvironmentVariable("Path", $Scope)
    $currentEntries = @()
    if ($currentRawPath) {
        $currentEntries = $currentRawPath -split ';'
    }

    $orderedPath = New-Object System.Collections.Generic.List[string]
    $seen = @{}

    foreach ($entry in $currentEntries) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $trimmed = $entry.Trim().TrimEnd('\\')
        $key = Get-PathKey -PathValue $trimmed
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $orderedPath.Add($trimmed)
        }
    }

    $added = New-Object System.Collections.Generic.List[string]
    foreach ($entry in $Entries) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $trimmed = $entry.Trim().TrimEnd('\\')
        if (-not (Test-Path $trimmed)) {
            continue
        }

        $key = Get-PathKey -PathValue $trimmed
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $orderedPath.Add($trimmed)
            $added.Add($trimmed)
        }
    }

    [Environment]::SetEnvironmentVariable("Path", ($orderedPath -join ';'), $Scope)
    return $added.ToArray()
}

# Function to install Android Studio
function Install-AndroidStudio {
    param(
        [string]$InstallerPath,
        [string]$InstallPath = "C:\Program Files\Android"
    )

    try {
        Write-Log "Installing Android Studio to $InstallPath..." "Cyan"

        # Create installation directory if it doesn't exist
        if (-not (Test-Path $InstallPath)) {
            New-Item -ItemType Directory -Force -Path $InstallPath | Out-Null
            Write-Log "`u{2714} Created installation directory: $InstallPath" "Green"
        }

        # Check if it's an executable installer
        $extension = [System.IO.Path]::GetExtension($InstallerPath).ToLower()

        if ($extension -eq ".exe") {
            # Run silent installation for .exe files
            Write-Log "Running Android Studio installer silently..." "Cyan"
            $process = Start-Process -FilePath $InstallerPath -ArgumentList "/S", "/D=$InstallPath" -Wait -PassThru -NoNewWindow

            if ($process.ExitCode -eq 0) {
                Write-Log "`u{2714} Android Studio installed successfully" "Green"
                return $true
            }

            Write-Log "`u{274C} Android Studio installation failed with exit code: $($process.ExitCode)" "Red" -IsError
            return $false
        }

        # For archive files, extract them
        Write-Log "Extracting Android Studio archive..." "Cyan"
        return Extract-Archive -ArchivePath $InstallerPath -DestinationPath $InstallPath
    }
    catch {
        Write-Log "`u{274C} Error installing Android Studio: $($_.Exception.Message)" "Red" -IsError
        return $false
    }
}

# Function to extract archives with robust tool handling
function Extract-Archive {
    param(
        [string]$ArchivePath,
        [string]$DestinationPath,
        [hashtable]$ToolInfo = $null
    )

    try {
        if (-not $ToolInfo) {
            $ToolInfo = Get-ExtractionTool -ArchivePath $ArchivePath
        }

        if (-not $ToolInfo -or -not $ToolInfo.Type) {
            Write-Log "`u{274C} No suitable extraction tool found for archive: $ArchivePath" "Red" -IsError
            return $false
        }

        # Create destination directory
        New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null

        switch ($ToolInfo.Type) {
            "PowerShellZip" {
                Expand-Archive -Path $ArchivePath -DestinationPath $DestinationPath -Force
            }

            "Tar" {
                & $ToolInfo.Tool -xzf $ArchivePath -C $DestinationPath
                if ($LASTEXITCODE -ne 0) {
                    throw "tar failed with exit code $LASTEXITCODE"
                }
            }

            "WinRAR" {
                & $ToolInfo.Tool x -y $ArchivePath "$DestinationPath\"
                if ($LASTEXITCODE -gt 1) {
                    throw "WinRAR failed with exit code $LASTEXITCODE"
                }
            }

            "SevenZip" {
                & $ToolInfo.Tool x $ArchivePath "-o$DestinationPath" -y
                if ($LASTEXITCODE -gt 1) {
                    throw "7-Zip failed with exit code $LASTEXITCODE"
                }
            }

            "SevenZipTarGz" {
                $tempDir = Join-Path $env:TEMP ("flutter_setup_" + [guid]::NewGuid().ToString())
                New-Item -ItemType Directory -Force -Path $tempDir | Out-Null

                try {
                    # Step 1: extract .gz layer to temp
                    & $ToolInfo.Tool x $ArchivePath "-o$tempDir" -y
                    if ($LASTEXITCODE -gt 1) {
                        throw "7-Zip failed while extracting .gz layer. Exit code: $LASTEXITCODE"
                    }

                    # Step 2: locate produced .tar and extract it to destination
                    $tarFile = Get-ChildItem -Path $tempDir -File -Filter "*.tar" -ErrorAction SilentlyContinue | Select-Object -First 1
                    if (-not $tarFile) {
                        throw "Unable to find .tar payload after extracting $ArchivePath"
                    }

                    & $ToolInfo.Tool x $tarFile.FullName "-o$DestinationPath" -y
                    if ($LASTEXITCODE -gt 1) {
                        throw "7-Zip failed while extracting .tar payload. Exit code: $LASTEXITCODE"
                    }
                }
                finally {
                    if (Test-Path $tempDir) {
                        Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
                    }
                }
            }

            default {
                throw "Unsupported extraction type: $($ToolInfo.Type)"
            }
        }

        Write-Log "`u{2714} Archive extracted successfully: $([System.IO.Path]::GetFileName($ArchivePath))" "Green"
        return $true
    }
    catch {
        Write-Log "`u{274C} Error extracting archive: $($_.Exception.Message)" "Red" -IsError
        return $false
    }
}

# Start log
"========== Script started ==========" | Out-File -FilePath $logFile -Encoding utf8

try {
    # Add a check for PowerShell version
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Log "`u{274C} PowerShell version 5 or higher is required." "Red" -IsError
        throw
    }

    # Add a check for script execution policy
    $executionPolicy = Get-ExecutionPolicy
    if ($executionPolicy -eq "Restricted") {
        Write-Log "`u{274C} Script execution is restricted. Please change the execution policy using 'Set-ExecutionPolicy RemoteSigned' as Administrator." "Red" -IsError
        throw
    }

    # Find archives (supports Flutter, Android Studio, and Android SDK)
    $flutterArchive = $null
    $gradleArchive = $null
    $androidStudioArchive = $null
    $androidSdkArchive = $null

    Write-Log "Setup mode: $Mode" "Cyan"
    Write-Log "Archive selection strategy: $ArchiveStrategy" "Cyan"
    Write-Log "PATH scope: $PathScope" "Cyan"

    # Flutter archive candidates
    $flutterPatterns = @("flutter*.rar", "flutter*.zip", "flutter*.7z", "flutter*.tar.gz")
    $flutterCandidates = @(Get-ArchiveCandidates -BasePath $scriptPath -Patterns $flutterPatterns -Strategy $ArchiveStrategy)

    if ($flutterCandidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Flutter archives found:" "Yellow"
        foreach ($file in $flutterCandidates) {
            Write-Log "`u{2022} $($file.Name)" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one by strategy ($ArchiveStrategy): $($flutterCandidates[0].Name)" "Yellow"
    }

    if ($flutterCandidates.Count -gt 0) {
        $flutterArchive = $flutterCandidates[0].FullName
        Write-Log "`u{2714} Selected Flutter archive: $($flutterCandidates[0].Name)" "Green"
    }

    # Android Studio archive candidates
    Write-Log "Searching for Android Studio files (android-studio*.*)..." "Cyan"
    $androidStudioPatterns = @("android-studio*.exe", "android-studio*.rar", "android-studio*.zip", "android-studio*.7z")
    $androidStudioCandidates = @(Get-ArchiveCandidates -BasePath $scriptPath -Patterns $androidStudioPatterns -Strategy $ArchiveStrategy)

    if ($androidStudioCandidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Android Studio files found:" "Yellow"
        foreach ($file in $androidStudioCandidates) {
            Write-Log "`u{2022} $($file.Name)" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one by strategy ($ArchiveStrategy): $($androidStudioCandidates[0].Name)" "Yellow"
    }

    if ($androidStudioCandidates.Count -gt 0) {
        $androidStudioArchive = $androidStudioCandidates[0].FullName
        Write-Log "`u{2714} Selected Android Studio file: $($androidStudioCandidates[0].Name)" "Green"
    }

    # Android SDK archive candidates (exclude android-studio*)
    Write-Log "Searching for Android SDK files (android*.rar/zip/7z or sdk*.rar/zip/7z, excluding android-studio*)..." "Cyan"
    $androidSdkPatterns = @("android*.rar", "android*.zip", "android*.7z", "sdk*.rar", "sdk*.zip", "sdk*.7z")
    $androidSdkCandidates = @(Get-ArchiveCandidates -BasePath $scriptPath -Patterns $androidSdkPatterns -Strategy $ArchiveStrategy | Where-Object {
        $_.Name -notlike "android-studio*" -and $_.Name -notlike "Android Studio*"
    })

    if ($ArchiveStrategy -eq "Latest") {
        $androidSdkCandidates = @($androidSdkCandidates | Sort-Object -Property LastWriteTime, Name -Descending)
    }
    else {
        $androidSdkCandidates = @($androidSdkCandidates | Sort-Object Name)
    }

    if ($androidSdkCandidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Android SDK archives found:" "Yellow"
        foreach ($file in $androidSdkCandidates) {
            Write-Log "`u{2022} $($file.Name)" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one by strategy ($ArchiveStrategy): $($androidSdkCandidates[0].Name)" "Yellow"
    }

    if ($androidSdkCandidates.Count -gt 0) {
        $androidSdkArchive = $androidSdkCandidates[0].FullName
        Write-Log "`u{2714} Selected Android SDK archive: $($androidSdkCandidates[0].Name)" "Green"
        Write-Log "`u{2714} Android SDK target path: $AndroidSdkRoot" "Green"
    }
    else {
        Write-Log "`u{26A0} No Android SDK archive found (excluding Android Studio files)" "Yellow"
    }

    # Gradle archive candidates
    $gradlePatterns = @(".gradle*.rar", ".gradle*.zip", ".gradle*.7z", ".gradle*.tar.gz")
    $gradleCandidates = @(Get-ArchiveCandidates -BasePath $scriptPath -Patterns $gradlePatterns -Strategy $ArchiveStrategy)

    if ($gradleCandidates.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Gradle archives found:" "Yellow"
        foreach ($file in $gradleCandidates) {
            Write-Log "`u{2022} $($file.Name)" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one by strategy ($ArchiveStrategy): $($gradleCandidates[0].Name)" "Yellow"
    }

    if ($gradleCandidates.Count -gt 0) {
        $gradleArchive = $gradleCandidates[0].FullName
        Write-Log "`u{2714} Selected Gradle archive: $($gradleCandidates[0].Name)" "Green"
    }

    # Required files
    if (-not $flutterArchive) {
        Write-Log "`u{274C} No Flutter archive found. Looking for files starting with 'flutter' (rar, zip, 7z, tar.gz)" "Red" -IsError
        throw
    }

    if (-not $androidStudioArchive) {
        Write-Log "`u{26A0} No Android Studio file found. Android Studio installation will be skipped." "Yellow"
    }

    if ($Mode -eq "Offline") {
        if (-not $androidSdkArchive) {
            Write-Log "`u{26A0} Offline mode: no Android SDK archive found. Android SDK extraction will be skipped." "Yellow"
        }

        if (-not $gradleArchive) {
            Write-Log "`u{26A0} Offline mode: no Gradle archive found. Gradle dependencies may download during first build." "Yellow"
        }
    }
    else {
        Write-Log "`u{26A0} Official mode: Android SDK extraction from archive is skipped. Use Android Studio SDK Manager." "Yellow"
        if ($gradleArchive) {
            Write-Log "`u{26A0} Official mode: Gradle archive provided but will be ignored." "Yellow"
        }
    }

    # Determine Flutter extraction tool
    $flutterToolInfo = Get-ExtractionTool -ArchivePath $flutterArchive
    if (-not $flutterToolInfo -or -not $flutterToolInfo.Type) {
        Write-Log "`u{274C} No suitable extraction tool found for $flutterArchive. Please install WinRAR, 7-Zip, or ensure tar is available." "Red" -IsError
        throw
    }

    if ($flutterToolInfo.Type -eq "PowerShellZip") {
        Write-Log "`u{2714} Using PowerShell built-in ZIP extraction" "Green"
    }
    else {
        Write-Log "`u{2714} Using extraction tool: $($flutterToolInfo.Tool)" "Green"
    }

    # Extraction paths (official-friendly defaults)
    $flutterDest = $FlutterRoot
    $gradleDest = $env:USERPROFILE
    $androidStudioDest = "C:\Program Files\Android"
    $androidSdkDest = $AndroidSdkRoot

    Write-Log "Flutter destination: $flutterDest" "Cyan"
    Write-Log "Android SDK destination: $androidSdkDest" "Cyan"

    # Ensure required destination directories exist
    $directories = @($flutterDest, $gradleDest)
    if ($androidStudioArchive) {
        $directories += $androidStudioDest
    }
    if ($Mode -eq "Offline" -and $androidSdkArchive) {
        $directories += $androidSdkDest
    }

    foreach ($dir in ($directories | Select-Object -Unique)) {
        if (-not (Test-Path $dir)) {
            try {
                New-Item -ItemType Directory -Force -Path $dir | Out-Null
                Write-Log "`u{2714} Created directory: $dir" "Green"
            }
            catch {
                Write-Log "`u{274C} Cannot create directory at $dir. Check permissions." "Red" -IsError
                throw
            }
        }
        else {
            Write-Log "`u{2714} Directory already exists: $dir" "Green"
        }
    }

    # Extract Flutter
    Write-Log "Extracting Flutter archive..." "Cyan"
    $flutterSuccess = Extract-Archive -ArchivePath $flutterArchive -DestinationPath $flutterDest -ToolInfo $flutterToolInfo

    if (-not $flutterSuccess) {
        Write-Log "`u{274C} Failed to extract Flutter archive" "Red" -IsError
        throw
    }

    Write-Log "`u{2714} Flutter extracted successfully" "Green"

    # Install/Extract Android Studio (if available)
    $androidStudioSuccess = $false
    if ($androidStudioArchive) {
        Write-Log "Processing Android Studio..." "Cyan"
        $androidStudioSuccess = Install-AndroidStudio -InstallerPath $androidStudioArchive -InstallPath $androidStudioDest

        if ($androidStudioSuccess) {
            Write-Log "`u{2714} Android Studio processed successfully" "Green"
        }
        else {
            Write-Log "`u{26A0} Android Studio installation encountered issues, but continuing..." "Yellow"
        }
    }

    # Extract Android SDK only in Offline mode
    $androidSdkSuccess = $false
    if ($Mode -eq "Offline" -and $androidSdkArchive) {
        Write-Log "Extracting Android SDK to: $androidSdkDest" "Cyan"
        $androidSdkSuccess = Extract-Archive -ArchivePath $androidSdkArchive -DestinationPath $androidSdkDest

        if ($androidSdkSuccess) {
            Write-Log "`u{2714} Android SDK extracted successfully to: $androidSdkDest" "Green"
        }
        else {
            Write-Log "`u{26A0} Android SDK extraction encountered issues, but continuing..." "Yellow"
        }
    }
    elseif ($Mode -eq "Official") {
        Write-Log "`u{26A0} Official mode: skipping Android SDK archive extraction." "Yellow"
    }

    # Extract Gradle cache only in Offline mode
    $gradleSuccess = $false
    if ($Mode -eq "Offline" -and $gradleArchive) {
        Write-Log "Extracting Gradle archive..." "Cyan"
        $gradleSuccess = Extract-Archive -ArchivePath $gradleArchive -DestinationPath $gradleDest

        if ($gradleSuccess) {
            Write-Log "`u{2714} Gradle dependencies extracted successfully" "Green"
        }
        else {
            Write-Log "`u{26A0} Gradle extraction encountered issues, but continuing..." "Yellow"
        }
    }
    elseif ($Mode -eq "Offline") {
        Write-Log "`u{26A0} Skipping Gradle extraction - dependencies may download automatically" "Yellow"
    }

    # Update PATH and Environment Variables
    Write-Log "Updating environment variables..." "Cyan"

    $envScope = $PathScope

    # Add Flutter to PATH safely
    $flutterBin = Join-Path $flutterDest "flutter\bin"
    $addedFlutterPaths = @(Add-PathEntries -Entries @($flutterBin) -Scope $envScope)
    if ($addedFlutterPaths.Count -gt 0) {
        foreach ($path in $addedFlutterPaths) {
            Write-Log "`u{2714} Added $path to PATH ($envScope scope)" "Green"
        }
    }
    else {
        Write-Log "`u{2714} flutter/bin already exists in PATH or was not found" "Yellow"
    }

    # Determine Android SDK home path
    $androidHome = $null
    $possibleSdkPaths = @(
        $androidSdkDest,
        (Join-Path $androidSdkDest "Sdk"),
        (Join-Path $androidSdkDest "sdk"),
        (Join-Path $androidSdkDest "android-sdk")
    ) | Select-Object -Unique

    if (($Mode -eq "Offline" -and $androidSdkSuccess) -or ($Mode -eq "Official" -and (Test-Path $androidSdkDest))) {
        foreach ($path in $possibleSdkPaths) {
            if (Test-Path $path) {
                $androidHome = $path
                Write-Log "`u{2714} Detected Android SDK at: $androidHome" "Green"
                break
            }
        }
    }
    elseif ($Mode -eq "Official") {
        Write-Log "`u{26A0} Android SDK not found yet at default path: $androidSdkDest" "Yellow"
        Write-Log "`u{26A0} Install SDK components from Android Studio SDK Manager, then rerun this script if needed." "Yellow"
    }
    elseif ($androidSdkArchive) {
        Write-Log "`u{26A0} Android SDK extraction failed, ANDROID_HOME not set" "Yellow"
    }
    else {
        Write-Log "`u{26A0} No Android SDK archive found, ANDROID_HOME not set" "Yellow"
    }

    if ($androidHome) {
        $currentAndroidHome = [Environment]::GetEnvironmentVariable("ANDROID_HOME", $envScope)

        if ($currentAndroidHome -ne $androidHome) {
            [Environment]::SetEnvironmentVariable("ANDROID_HOME", $androidHome, $envScope)
            Write-Log "`u{2714} Set ANDROID_HOME to: $androidHome ($envScope scope)" "Green"
        }
        else {
            Write-Log "`u{2714} ANDROID_HOME already set correctly to: $androidHome" "Yellow"
        }

        # Add modern and legacy Android SDK paths
        $androidSdkTools = @(
            (Join-Path $androidHome "platform-tools"),
            (Join-Path $androidHome "cmdline-tools\latest\bin"),
            (Join-Path $androidHome "emulator"),
            (Join-Path $androidHome "tools"),
            (Join-Path $androidHome "tools\bin")
        )

        $addedAndroidPaths = @(Add-PathEntries -Entries $androidSdkTools -Scope $envScope)
        if ($addedAndroidPaths.Count -gt 0) {
            foreach ($path in $addedAndroidPaths) {
                Write-Log "`u{2714} Added $path to PATH ($envScope scope)" "Green"
            }
        }
        else {
            Write-Log "`u{2714} No new Android SDK paths added to PATH" "Yellow"
        }
    }

    Write-Log "Setup completed successfully!" "Green"
    Write-Log "Summary of installations:" "Cyan"
    Write-Log "`u{2022} Mode: $Mode" "White"
    Write-Log "`u{2022} PATH scope: $envScope" "White"
    Write-Log "`u{2022} Flutter: Installed to $flutterDest" "White"

    if ($androidStudioArchive -and $androidStudioSuccess) {
        Write-Log "`u{2022} Android Studio: Installed to $androidStudioDest" "White"
    }
    else {
        Write-Log "`u{2022} Android Studio: Not installed (file not found or installation failed)" "Yellow"
    }

    if ($androidHome) {
        Write-Log "`u{2022} Android SDK: Detected at $androidHome" "White"
        Write-Log "`u{2022} ANDROID_HOME: Set to $androidHome" "White"
    }
    elseif ($Mode -eq "Official") {
        Write-Log "`u{2022} Android SDK: Managed by Android Studio SDK Manager (not extracted by script in Official mode)" "Yellow"
    }
    else {
        Write-Log "`u{2022} Android SDK: Not installed (archive not found or extraction failed)" "Yellow"
    }

    if ($Mode -eq "Offline" -and $gradleArchive -and $gradleSuccess) {
        Write-Log "`u{2022} Gradle: Extracted to $gradleDest" "White"
    }
    elseif ($Mode -eq "Offline") {
        Write-Log "`u{2022} Gradle: Will be downloaded automatically when needed" "Yellow"
    }

    Write-Log "`nIMPORTANT: Restart PowerShell or your PC to apply environment variable changes." "Yellow"
    Write-Log "Run verification commands:" "Cyan"
    Write-Log "`u{2022} flutter --version" "White"
    Write-Log "`u{2022} dart --version" "White"
    Write-Log "`u{2022} flutter doctor" "White"
    Write-Log "`u{2022} flutter doctor --android-licenses" "White"

    if ($Mode -eq "Official") {
        Write-Log "`nOfficial mode next steps:" "Cyan"
        Write-Log "`u{2022} Open Android Studio" "White"
        Write-Log "`u{2022} Install Android SDK components from SDK Manager" "White"
        Write-Log "`u{2022} Accept licenses with: flutter doctor --android-licenses" "White"
    }
}
catch {
    Write-Log "`u{203C} An error occurred during execution. Check log for details." "Red" -IsError
}
finally {
    "========== Script finished ==========" | Add-Content -Path $logFile -Encoding utf8

    if (-not $global:HasError -and -not $KeepLog) {
        # Delete log file if everything went fine and KeepLog was not requested
        Remove-Item $logFile -Force
        Write-Host "`u{1F5D1} Log file deleted (no errors)." -ForegroundColor Cyan
    }
    else {
        Write-Host "`u{1F4C4} Log file kept at: $logFile" -ForegroundColor Yellow
    }

    if (-not $global:HasError) {
        # Professional welcome message
        Write-Host "`n" -ForegroundColor Cyan
        Write-Host "🎉 Flutter Development Environment Setup Complete! 🎉" -ForegroundColor Magenta
        Write-Host "Your development environment is now ready for Flutter app development!" -ForegroundColor Green
        Write-Host "`n📱 You can now create amazing mobile applications with Flutter!" -ForegroundColor Cyan
        Write-Host "🚀 Start your first project with: flutter create my_app" -ForegroundColor Yellow
        Write-Host "🔧 Check your installation with: flutter doctor" -ForegroundColor Yellow
        Write-Host "`n💡 Happy coding and welcome to the Flutter community!" -ForegroundColor Green
        Write-Host "`n" -ForegroundColor Cyan
    }
}
