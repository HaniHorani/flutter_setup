# Self-elevate the script if required
if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] 'Administrator')) {

    # script path
    $script = $MyInvocation.MyCommand.Path

    # pass any arguments that exist when running
    $args = $MyInvocation.UnboundArguments -join ' '

    # set PowerShell options to work in a new window with Admin permissions
    $psArgs = "-NoProfile -ExecutionPolicy Bypass -NoExit -File `"$script`" $args"

    # start the new process with Admin permissions
    Start-Process -FilePath "powershell.exe" -ArgumentList $psArgs -Verb RunAs

    # stop the current script
    exit
}
#  add check for existing flutter installation and back it up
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
            else {
                Write-Log "`u{274C} Android Studio installation failed with exit code: $($process.ExitCode)" "Red" -IsError
                return $false
            }
        }
        else {
            # For archive files, extract them
            Write-Log "Extracting Android Studio archive..." "Cyan"
            return Extract-Archive -ArchivePath $InstallerPath -DestinationPath $InstallPath
        }
    }
    catch {
        Write-Log "`u{274C} Error installing Android Studio: $($_.Exception.Message)" "Red" -IsError
        return $false
    }
}

# Function to extract archives with proper error handling
function Extract-Archive {
    param(
        [string]$ArchivePath,
        [string]$DestinationPath,
        [string]$ExtractionTool = $null,
        [string]$ExtractionCommand = $null
    )
    
    try {
        if (-not $ExtractionTool -or -not $ExtractionCommand) {
            # Determine extraction tool if not provided
            $archiveExtension = [System.IO.Path]::GetExtension($ArchivePath).ToLower()
            $toolInfo = Get-ExtractionTool -Extension $archiveExtension
            $ExtractionTool = $toolInfo.Tool
            $ExtractionCommand = $toolInfo.Command
        }
        
        if (-not $ExtractionTool) {
            Write-Log "`u{274C} No suitable extraction tool found for archive: $ArchivePath" "Red" -IsError
            return $false
        }
        
        # Create destination directory
        New-Item -ItemType Directory -Force -Path $DestinationPath | Out-Null
        
        if ($ExtractionTool -eq "PowerShell") {
            # Use PowerShell Expand-Archive for ZIP files
            Expand-Archive -Path $ArchivePath -DestinationPath $DestinationPath -Force
        }
        else {
            # Use external tool (WinRAR, 7-Zip, tar)
            if ($ExtractionCommand -eq "-xzf") {
                # tar command
                & $ExtractionTool $ExtractionCommand $ArchivePath -C $DestinationPath
            }
            else {
                # WinRAR or 7-Zip command
                & $ExtractionTool x -y "`"$ArchivePath`"" "`"$DestinationPath\`""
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

# Function to get extraction tool information
function Get-ExtractionTool {
    param([string]$Extension)
    
    $result = @{ Tool = $null; Command = $null }
    
    switch ($Extension) {
        ".rar" {
            # Find WinRAR
            $winrar = (Get-Command "rar.exe" -ErrorAction SilentlyContinue).Source
            if (-not $winrar) {
                $possiblePaths = @(
                    "C:\Program Files\WinRAR\rar.exe",
                    "C:\Program Files (x86)\WinRAR\rar.exe"
                )
                foreach ($path in $possiblePaths) {
                    if (Test-Path $path) {
                        $winrar = $path
                        break
                    }
                }
            }
            if ($winrar) {
                $result.Tool = $winrar
                $result.Command = "x -y"
            }
        }
        ".zip" {
            # Use PowerShell built-in Expand-Archive
            $result.Tool = "PowerShell"
            $result.Command = "Expand-Archive"
        }
        ".7z" {
            # Find 7-Zip
            $sevenzip = (Get-Command "7z.exe" -ErrorAction SilentlyContinue).Source
            if (-not $sevenzip) {
                $possiblePaths = @(
                    "C:\Program Files\7-Zip\7z.exe",
                    "C:\Program Files (x86)\7-Zip\7z.exe"
                )
                foreach ($path in $possiblePaths) {
                    if (Test-Path $path) {
                        $sevenzip = $path
                        break
                    }
                }
            }
            if ($sevenzip) {
                $result.Tool = $sevenzip
                $result.Command = "x -y"
            }
        }
        ".gz" {
            # For tar.gz files, try to find tar or 7-Zip
            $tar = (Get-Command "tar.exe" -ErrorAction SilentlyContinue).Source
            if ($tar) {
                $result.Tool = $tar
                $result.Command = "-xzf"
            }
            else {
                # Try 7-Zip as fallback
                $sevenzip = (Get-Command "7z.exe" -ErrorAction SilentlyContinue).Source
                if (-not $sevenzip) {
                    $possiblePaths = @(
                        "C:\Program Files\7-Zip\7z.exe",
                        "C:\Program Files (x86)\7-Zip\7z.exe"
                    )
                    foreach ($path in $possiblePaths) {
                        if (Test-Path $path) {
                            $sevenzip = $path
                            break
                        }
                    }
                }
                if ($sevenzip) {
                    $result.Tool = $sevenzip
                    $result.Command = "x -y"
                }
            }
        }
    }
    
    return $result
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
    
    # Look for Flutter archive with any name starting with "flutter" and any extension
    $flutterPatterns = @("flutter*.rar", "flutter*.zip", "flutter*.7z", "flutter*.tar.gz")
    $allFlutterFiles = @()
    
    foreach ($pattern in $flutterPatterns) {
        $found = Get-ChildItem -Path $scriptPath -Name $pattern -ErrorAction SilentlyContinue
        if ($found) {
            $allFlutterFiles += $found
        }
    }
    
    if ($allFlutterFiles.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Flutter archives found:" "Yellow"
        foreach ($file in $allFlutterFiles) {
            Write-Log "`u{2022} $file" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one: $($allFlutterFiles[0])" "Yellow"
        Write-Log "`u{26A0} To use a different version, rename or move other Flutter archives" "Yellow"
    }
    
    if ($allFlutterFiles.Count -gt 0) {
        $flutterArchive = Join-Path $scriptPath $allFlutterFiles[0]
        Write-Log "`u{2714} Selected Flutter archive: $($allFlutterFiles[0])" "Green"
    }
    
    # Look for Android Studio archive (must start with "android-studio")
    Write-Log "Searching for Android Studio files (android-studio*.*)..." "Cyan"
    $androidStudioPatterns = @("android-studio*.exe", "android-studio*.rar", "android-studio*.zip", "android-studio*.7z")
    $allAndroidStudioFiles = @()
    
    foreach ($pattern in $androidStudioPatterns) {
        $found = Get-ChildItem -Path $scriptPath -Name $pattern -ErrorAction SilentlyContinue
        if ($found) {
            if ($found -is [System.Array]) {
                $allAndroidStudioFiles += $found
            }
            else {
                $allAndroidStudioFiles += $found
            }
        }
    }
    
    # Remove duplicates
    $allAndroidStudioFiles = $allAndroidStudioFiles | Select-Object -Unique
    
    if ($allAndroidStudioFiles.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Android Studio files found:" "Yellow"
        foreach ($file in $allAndroidStudioFiles) {
            Write-Log "`u{2022} $file" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one: $($allAndroidStudioFiles[0])" "Yellow"
    }
    
    if ($allAndroidStudioFiles.Count -gt 0) {
        $androidStudioArchive = Join-Path $scriptPath $allAndroidStudioFiles[0]
        Write-Log "`u{2714} Selected Android Studio file: $($allAndroidStudioFiles[0])" "Green"
    }
    
    # Look for Android SDK archive (exclude android-studio files)
    # Search for files that start with "android" but NOT "android-studio"
    # Also search for files starting with "sdk"
    Write-Log "Searching for Android SDK files (android*.rar/zip/7z or sdk*.rar/zip/7z, excluding android-studio*)..." "Cyan"
    $allAndroidSdkFiles = @()
    
    # Get all files in the script directory
    $allFiles = Get-ChildItem -Path $scriptPath -File -ErrorAction SilentlyContinue | Where-Object {
        $name = $_.Name
        # Check if file matches Android SDK patterns but NOT Android Studio
        ($name -like "android*.rar" -or $name -like "android*.zip" -or $name -like "android*.7z" -or 
        $name -like "sdk*.rar" -or $name -like "sdk*.zip" -or $name -like "sdk*.7z") -and
        $name -notlike "android-studio*" -and $name -notlike "Android Studio*"
    }
    
    # Convert to names and exclude any files already identified as Android Studio
    foreach ($file in $allFiles) {
        $fileName = $file.Name
        $isAndroidStudio = $false
        
        # Double-check: exclude if it's in the Android Studio list
        foreach ($studioFile in $allAndroidStudioFiles) {
            if ($fileName -eq $studioFile) {
                $isAndroidStudio = $true
                break
            }
        }
        
        if (-not $isAndroidStudio) {
            $allAndroidSdkFiles += $fileName
        }
    }
    
    # Remove duplicates
    $allAndroidSdkFiles = $allAndroidSdkFiles | Select-Object -Unique
    
    if ($allAndroidSdkFiles.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Android SDK archives found:" "Yellow"
        foreach ($file in $allAndroidSdkFiles) {
            Write-Log "`u{2022} $file" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one: $($allAndroidSdkFiles[0])" "Yellow"
        Write-Log "`u{26A0} To use a different version, rename or move other Android SDK archives" "Yellow"
    }
    
    if ($allAndroidSdkFiles.Count -gt 0) {
        $androidSdkArchive = Join-Path $scriptPath $allAndroidSdkFiles[0]
        Write-Log "`u{2714} Selected Android SDK archive: $($allAndroidSdkFiles[0])" "Green"
        Write-Log "`u{2714} Android SDK will be extracted to: C:\Users\$env:USERNAME\AppData\Android" "Green"
    }
    else {
        Write-Log "`u{26A0} No Android SDK archive found (excluding Android Studio files)" "Yellow"
        Write-Log "`u{26A0} Looking for files starting with 'android' (but not 'android-studio') or 'sdk'" "Yellow"
    }
    
    # Look for Gradle archive with any name starting with ".gradle" and any extension
    $gradlePatterns = @(".gradle*.rar", ".gradle*.zip", ".gradle*.7z", ".gradle*.tar.gz")
    $allGradleFiles = @()
    
    foreach ($pattern in $gradlePatterns) {
        $found = Get-ChildItem -Path $scriptPath -Name $pattern -ErrorAction SilentlyContinue
        if ($found) {
            $allGradleFiles += $found
        }
    }
    
    if ($allGradleFiles.Count -gt 1) {
        Write-Log "`u{26A0} Multiple Gradle archives found:" "Yellow"
        foreach ($file in $allGradleFiles) {
            Write-Log "`u{2022} $file" "Yellow"
        }
        Write-Log "`u{26A0} Using the first one: $($allGradleFiles[0])" "Yellow"
        Write-Log "`u{26A0} To use a different version, rename or move other Gradle archives" "Yellow"
    }
    
    if ($allGradleFiles.Count -gt 0) {
        $gradleArchive = Join-Path $scriptPath $allGradleFiles[0]
        Write-Log "`u{2714} Selected Gradle archive: $($allGradleFiles[0])" "Green"
    }

    # Add a check for required files
    if (-not $flutterArchive) {
        Write-Log "`u{274C} No Flutter archive found. Looking for files starting with 'flutter' (rar, zip, 7z, tar.gz)" "Red" -IsError
        throw
    }
    
    # Android Studio and SDK checks
    if (-not $androidStudioArchive) {
        Write-Log "`u{26A0} No Android Studio archive found. Android Studio installation will be skipped." "Yellow"
        Write-Log "`u{26A0} You can manually install Android Studio later from: https://developer.android.com/studio" "Yellow"
    }
    
    if (-not $androidSdkArchive) {
        Write-Log "`u{26A0} No Android SDK archive found. Android SDK installation will be skipped." "Yellow"
        Write-Log "`u{26A0} Android SDK will be downloaded automatically when needed." "Yellow"
    }
    
    # Gradle archive is optional
    if (-not $gradleArchive) {
        Write-Log "`u{26A0} No Gradle archive found. Gradle dependencies will be downloaded automatically on first Flutter build." "Yellow"
        Write-Log "`u{26A0} This may take longer on first run but is perfectly normal." "Yellow"
    }

    # Find extraction tool based on archive type
    $extractionTool = $null
    $extractionCommand = $null
    $archiveExtension = [System.IO.Path]::GetExtension($flutterArchive).ToLower()
    
    switch ($archiveExtension) {
        ".rar" {
            # Find WinRAR
            $winrar = (Get-Command "rar.exe" -ErrorAction SilentlyContinue).Source
            if (-not $winrar) {
                $possiblePaths = @(
                    "C:\Program Files\WinRAR\rar.exe",
                    "C:\Program Files (x86)\WinRAR\rar.exe"
                )
                foreach ($path in $possiblePaths) {
                    if (Test-Path $path) {
                        $winrar = $path
                        break
                    }
                }
            }
            if ($winrar) {
                $extractionTool = $winrar
                $extractionCommand = "x -y"
                Write-Log "`u{2714} WinRAR found at: $winrar" "Green"
            }
        }
        ".zip" {
            # Use PowerShell built-in Expand-Archive
            $extractionTool = "PowerShell"
            $extractionCommand = "Expand-Archive"
            Write-Log "`u{2714} Using PowerShell built-in ZIP extraction" "Green"
        }
        ".7z" {
            # Find 7-Zip
            $sevenzip = (Get-Command "7z.exe" -ErrorAction SilentlyContinue).Source
            if (-not $sevenzip) {
                $possiblePaths = @(
                    "C:\Program Files\7-Zip\7z.exe",
                    "C:\Program Files (x86)\7-Zip\7z.exe"
                )
                foreach ($path in $possiblePaths) {
                    if (Test-Path $path) {
                        $sevenzip = $path
                        break
                    }
                }
            }
            if ($sevenzip) {
                $extractionTool = $sevenzip
                $extractionCommand = "x -y"
                Write-Log "`u{2714} 7-Zip found at: $sevenzip" "Green"
            }
        }
        ".gz" {
            # For tar.gz files, try to find tar or 7-Zip
            $tar = (Get-Command "tar.exe" -ErrorAction SilentlyContinue).Source
            if ($tar) {
                $extractionTool = $tar
                $extractionCommand = "-xzf"
                Write-Log "`u{2714} tar found at: $tar" "Green"
            }
            else {
                # Try 7-Zip as fallback
                $sevenzip = (Get-Command "7z.exe" -ErrorAction SilentlyContinue).Source
                if (-not $sevenzip) {
                    $possiblePaths = @(
                        "C:\Program Files\7-Zip\7z.exe",
                        "C:\Program Files (x86)\7-Zip\7z.exe"
                    )
                    foreach ($path in $possiblePaths) {
                        if (Test-Path $path) {
                            $sevenzip = $path
                            break
                        }
                    }
                }
                if ($sevenzip) {
                    $extractionTool = $sevenzip
                    $extractionCommand = "x -y"
                    Write-Log "`u{2714} 7-Zip found at: $sevenzip (for tar.gz)" "Green"
                }
            }
        }
    }

    # Add a check for extraction tool installation
    if (-not $extractionTool) {
        Write-Log "`u{274C} No suitable extraction tool found for $archiveExtension files. Please install WinRAR, 7-Zip, or ensure tar is available." "Red" -IsError
        throw
    }

    # Extraction paths
    $flutterDest = "C:\dev"
    $gradleDest = "C:\Users\$env:USERNAME"
    $androidStudioDest = "C:\Program Files\Android"
    $androidSdkDest = "C:\Users\$env:USERNAME\AppData\Android\Sdk"

    # Add a check for write permissions in destination directories
    $directories = @($flutterDest, $gradleDest, $androidStudioDest, $androidSdkDest)
    
    foreach ($dir in $directories) {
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

    # Extract flutter
    Write-Log "Extracting Flutter archive..." "Cyan"
    $flutterSuccess = Extract-Archive -ArchivePath $flutterArchive -DestinationPath $flutterDest -ExtractionTool $extractionTool -ExtractionCommand $extractionCommand
    
    if (-not $flutterSuccess) {
        Write-Log "`u{274C} Failed to extract Flutter archive" "Red" -IsError
        throw
    }
    
    Write-Log "`u{2714} Flutter extracted successfully" "Green"

    # Install/Extract Android Studio (if available)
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

    # Extract Android SDK (if available)
    $androidSdkSuccess = $false
    if ($androidSdkArchive) {
        Write-Log "Extracting Android SDK to: $androidSdkDest" "Cyan"
        $androidSdkSuccess = Extract-Archive -ArchivePath $androidSdkArchive -DestinationPath $androidSdkDest
        
        if ($androidSdkSuccess) {
            Write-Log "`u{2714} Android SDK extracted successfully to: $androidSdkDest" "Green"
            
            # Verify extraction and find actual SDK path
            $possibleSdkPaths = @(
                (Join-Path $androidSdkDest "Sdk"),
                (Join-Path $androidSdkDest "sdk"),
                $androidSdkDest
            )
            
            $actualSdkPath = $null
            foreach ($path in $possibleSdkPaths) {
                if (Test-Path $path) {
                    $actualSdkPath = $path
                    Write-Log "`u{2714} Found Android SDK at: $actualSdkPath" "Green"
                    break
                }
            }
        }
        else {
            Write-Log "`u{26A0} Android SDK extraction encountered issues, but continuing..." "Yellow"
        }
    }

    # Extract gradle (only if archive exists)
    if ($gradleArchive) {
        Write-Log "Extracting Gradle archive..." "Cyan"
        $gradleSuccess = Extract-Archive -ArchivePath $gradleArchive -DestinationPath $gradleDest
        
        if ($gradleSuccess) {
            Write-Log "`u{2714} Gradle dependencies extracted successfully" "Green"
        }
        else {
            Write-Log "`u{26A0} Gradle extraction encountered issues, but continuing..." "Yellow"
        }
    }
    else {
        Write-Log "`u{26A0} Skipping Gradle extraction - will be downloaded automatically" "Yellow"
    }

    # Update PATH and Environment Variables
    Write-Log "Updating environment variables..." "Cyan"
    
    # Add Flutter to PATH
    $flutterBin = Join-Path $flutterDest "flutter\bin"
    $currentPath = [Environment]::GetEnvironmentVariable("Path", "User")

    if ($currentPath -notlike "*$flutterBin*") {
        $newPath = "$currentPath;$flutterBin"
        [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
        Write-Log "`u{2714} Added $flutterBin to PATH" "Green"
    }
    else {
        Write-Log "`u{2714} flutter/bin already exists in PATH" "Yellow"
    }
    
    # Set ANDROID_HOME environment variable (if Android SDK was extracted)
    $androidHome = $null
    if ($androidSdkArchive -and $androidSdkSuccess) {
        # Try to find the actual SDK path
        $possibleSdkPaths = @(
            (Join-Path $androidSdkDest "Sdk"),
            (Join-Path $androidSdkDest "sdk"),
            (Join-Path $androidSdkDest "android-sdk"),
            $androidSdkDest
        )
        
        foreach ($path in $possibleSdkPaths) {
            if (Test-Path $path) {
                $androidHome = $path
                Write-Log "`u{2714} Detected Android SDK at: $androidHome" "Green"
                break
            }
        }
        
        # If no specific SDK folder found, use the destination directory
        if (-not $androidHome) {
            $androidHome = $androidSdkDest
            Write-Log "`u{26A0} Using Android SDK destination directory: $androidHome" "Yellow"
        }
        
        $currentAndroidHome = [Environment]::GetEnvironmentVariable("ANDROID_HOME", "User")
        
        if ($currentAndroidHome -ne $androidHome) {
            [Environment]::SetEnvironmentVariable('ANDROID_HOME', $androidHome, 'User')
            Write-Log "`u{2714} Set ANDROID_HOME to: $androidHome" "Green"
            
            # Also add Android SDK tools to PATH
            $androidSdkTools = @(
                (Join-Path $androidHome "tools"),
                (Join-Path $androidHome "tools\bin"),
                (Join-Path $androidHome "platform-tools"),
                (Join-Path $androidHome "build-tools")
            )
            
            $pathUpdated = $false
            $currentPath = [Environment]::GetEnvironmentVariable("Path", "User")
            foreach ($toolPath in $androidSdkTools) {
                if ((Test-Path $toolPath) -and ($currentPath -notlike "*$toolPath*")) {
                    $currentPath = "$currentPath;$toolPath"
                    $pathUpdated = $true
                    Write-Log "`u{2714} Added $toolPath to PATH" "Green"
                }
            }
            
            if ($pathUpdated) {
                [Environment]::SetEnvironmentVariable('Path', $currentPath, 'User')
            }
        }
        else {
            Write-Log "`u{2714} ANDROID_HOME already set correctly to: $androidHome" "Yellow"
        }
    }
    elseif ($androidSdkArchive) {
        Write-Log "`u{26A0} Android SDK extraction failed, ANDROID_HOME not set" "Yellow"
    }
    else {
        Write-Log "`u{26A0} No Android SDK archive found, ANDROID_HOME not set" "Yellow"
        Write-Log "`u{26A0} You can set it manually later: ANDROID_HOME = C:\Users\$env:USERNAME\AppData\Android\Sdk" "Yellow"
    }

    Write-Log "Setup completed successfully!" "Green"
    Write-Log "Summary of installations:" "Cyan"
    Write-Log "`u{2022} Flutter: Installed to $flutterDest" "White"
    
    if ($androidStudioArchive -and $androidStudioSuccess) {
        Write-Log "`u{2022} Android Studio: Installed to $androidStudioDest" "White"
    }
    else {
        Write-Log "`u{2022} Android Studio: Not installed (archive not found or installation failed)" "Yellow"
    }
    
    if ($androidSdkArchive -and $androidSdkSuccess) {
        Write-Log "`u{2022} Android SDK: Installed to $androidSdkDest" "White"
        Write-Log "`u{2022} ANDROID_HOME: Set to $(if ($androidHome) { $androidHome } else { 'Not set' })" "White"
    }
    else {
        Write-Log "`u{2022} Android SDK: Not installed (archive not found or extraction failed)" "Yellow"
    }
    
    if ($gradleArchive -and $gradleSuccess) {
        Write-Log "`u{2022} Gradle: Extracted to $gradleDest" "White"
    }
    else {
        Write-Log "`u{2022} Gradle: Will be downloaded automatically when needed" "Yellow"
    }
    
    Write-Log "`nIMPORTANT: Restart PowerShell or your PC to apply environment variable changes." "Yellow"
    
    if ($androidStudioArchive -and $androidStudioSuccess) {
        Write-Log "`nNext steps:" "Cyan"
        Write-Log "`u{2022} Launch Android Studio from: $androidStudioDest" "White"
        Write-Log "`u{2022} Complete the Android Studio setup wizard" "White"
        Write-Log "`u{2022} Install Android SDK components through Android Studio" "White"
    }
}
catch {
    Write-Log "`u{203C} An error occurred during execution. Check log for details." "Red" -IsError
}
finally {
    "========== Script finished ==========" | Add-Content -Path $logFile -Encoding utf8

    if (-not $global:HasError) {
        # Delete log file if everything went fine
        Remove-Item $logFile -Force
        Write-Host "`u{1F5D1} Log file deleted (no errors)." -ForegroundColor Cyan
        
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
    else {
        Write-Host "`u{1F4C4} Log file kept at: $logFile" -ForegroundColor Yellow
    }
}

Write-Host "Press Enter to exit..." -ForegroundColor Cyan
Read-Host
