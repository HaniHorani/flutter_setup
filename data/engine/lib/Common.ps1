#Requires -Version 5.1
<#
.SYNOPSIS
    Core utilities for Universal Flutter Installer (PS 5.1 compatible).
#>

$script:SetupLogPath = $null
$script:SetupHasError = $false
$script:CreatedPaths = New-Object System.Collections.Generic.List[string]

function Initialize-SetupLog {
    param(
        [string]$LogPath
    )
    if ([string]::IsNullOrWhiteSpace($LogPath)) {
        $logDir = Join-Path $env:LOCALAPPDATA "FlutterSetup\logs"
        if (-not (Test-Path $logDir)) {
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        }
        $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $LogPath = Join-Path $logDir "setup-$stamp.log"
    } else {
        $parent = Split-Path -Parent $LogPath
        if ($parent -and -not (Test-Path $parent)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
    }

    $script:SetupLogPath = $LogPath
    $script:SetupHasError = $false
    $header = "========== Flutter Setup started $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') =========="
    $header | Out-File -FilePath $script:SetupLogPath -Encoding UTF8
    return $script:SetupLogPath
}

function Get-SetupLogPath {
    return $script:SetupLogPath
}

function Get-SetupHasError {
    return $script:SetupHasError
}

function Write-SetupLog {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [ValidateSet("INFO", "OK", "SKIP", "WARN", "FAIL", "STEP")]
        [string]$Level = "INFO",
        [switch]$NoConsole
    )

    $colorMap = @{
        "INFO" = "White"
        "OK"   = "Green"
        "SKIP" = "DarkCyan"
        "WARN" = "Yellow"
        "FAIL" = "Red"
        "STEP" = "Cyan"
    }

    $tag = "[$Level]"
    $display = "$tag $Message"
    $entry = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $display"

    if (-not $NoConsole) {
        Write-Host $display -ForegroundColor $colorMap[$Level]
    }

    if ($script:SetupLogPath) {
        Add-Content -Path $script:SetupLogPath -Value $entry -Encoding UTF8 -ErrorAction SilentlyContinue
    }

    if ($Level -eq "FAIL") {
        $script:SetupHasError = $true
    }
}

function Test-IsSafePath {
    param(
        [AllowEmptyString()]
        [string]$Path
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if ($Path -match '\s') { return $false }
    # Require pure printable ASCII (0x21..0x7E)
    if ($Path -match '[^\x21-\x7E]') { return $false }
    # Reject illegal Windows path chars (" < > | * ?) AND PATH/env-var separators (; %)
    if ($Path -match '["<>|\*\?;%]') { return $false }
    return $true
}

function Normalize-DirectoryPath {
    param(
        [AllowEmptyString()]
        [string]$Path
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { return "" }
    $trimmed = $Path.Trim()
    # Keep trailing backslash for drive roots like C:\ or D:\ (TrimEnd('\') turns "D:\" into relative "D:")
    if ($trimmed -match '^[A-Za-z]:\\*$') {
        return ($trimmed.Substring(0, 2) + '\')
    }
    return $trimmed.TrimEnd('\')
}

function Test-ValidInstallPath {
    <#
    .SYNOPSIS
        Validates a custom user-supplied Windows install directory path.
        Rejects relative paths, illegal characters (" < > | * ? ; %), secondary colons,
        path traversal (..), Windows reserved device names, protected system directories,
        non-existent drives, and multiline strings; warns on spaces or non-ASCII characters.
        When -DisallowDestructiveRoot is set (e.g. for AndroidSdkRoot which uses -ReplaceTarget),
        also rejects drive roots (C:\) and user profile root directories to prevent data loss.
    #>
    param(
        [AllowEmptyString()]
        [string]$Path,
        [switch]$DisallowDestructiveRoot
    )
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return [PSCustomObject]@{ Valid = $true; Warning = ""; Error = "" } # Empty = use safe default
    }
    $trimmed = $Path.Trim()
    if ($trimmed -match '[\r\n]') {
        return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Path cannot contain line breaks." }
    }
    if ($trimmed -match '["<>|\*\?]') {
        return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Path contains illegal Windows characters (`" < > | * ?)." }
    }
    if ($trimmed -match '[;%]') {
        return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Path cannot contain ';' or '%' (corrupts Windows PATH environment variables)." }
    }
    if ($trimmed -notmatch '^[A-Za-z]:\\') {
        return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Path must be an absolute Windows drive path (e.g. C:\src)." }
    }
    if ($trimmed.Substring(2) -match ':') {
        return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Path contains an illegal colon outside the drive letter." }
    }
    if ($trimmed -match '(^|\\)\.\.(\\|$)') {
        return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Path cannot contain parent directory traversal ('..')." }
    }
    $segments = @($trimmed.Substring(3) -split '[\\/]' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    foreach ($seg in $segments) {
        $baseSeg = ($seg -split '\.')[0].ToUpperInvariant()
        if ($baseSeg -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$') {
            return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Path contains reserved Windows device name '$seg'." }
        }
    }
    if ($trimmed.Length -gt 180) {
        return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Path is too long (> 180 chars); Flutter/Gradle builds may fail." }
    }
    $driveRoot = $trimmed.Substring(0, 3)
    if (-not [System.IO.Directory]::Exists($driveRoot)) {
        return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Drive '$driveRoot' does not exist on this computer." }
    }

    # Block protected Windows system directories for all install targets
    $normLower = (Normalize-DirectoryPath -Path $trimmed).ToLowerInvariant()
    $protectedSystemRoots = @(
        $env:SystemRoot,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:ProgramData,
        (Join-Path $driveRoot "Windows"),
        (Join-Path $driveRoot "Users")
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { (Normalize-DirectoryPath -Path $_).ToLowerInvariant() } | Select-Object -Unique

    foreach ($sysDir in $protectedSystemRoots) {
        if ($normLower -eq $sysDir -or ($normLower.StartsWith($sysDir + "\") -and $sysDir -like '*\windows')) {
            return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Cannot install into protected Windows system directory '$trimmed'." }
        }
    }

    if ($DisallowDestructiveRoot) {
        if ($normLower -match '^[a-z]:\\$') {
            return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Android SDK requires a dedicated subfolder (e.g. C:\src\Android\Sdk), not a drive root '$trimmed'." }
        }
        $userDangerRoots = @(
            $env:USERPROFILE,
            (Join-Path $env:USERPROFILE "Desktop"),
            (Join-Path $env:USERPROFILE "Documents"),
            (Join-Path $env:USERPROFILE "Downloads")
        ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { (Normalize-DirectoryPath -Path $_).ToLowerInvariant() }
        if ($userDangerRoots -contains $normLower) {
            return [PSCustomObject]@{ Valid = $false; Warning = ""; Error = "Android SDK requires a dedicated subfolder (e.g. $trimmed\Android\Sdk) to prevent overwriting your personal files." }
        }
    }

    $warn = ""
    if (-not (Test-IsSafePath -Path $trimmed)) {
        $warn = "Path contains spaces or non-ASCII characters; Flutter/Android SDK tools work best in a clean ASCII path like C:\src."
    }
    return [PSCustomObject]@{ Valid = $true; Warning = $warn; Error = "" }
}

function Test-InstallPathsSafeCombination {
    <#
    .SYNOPSIS
        Prevents catastrophic overlap where AndroidSdkRoot (-ReplaceTarget) equals or contains
        FlutterRoot\flutter (or vice versa), which would wipe Flutter right after installing it.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$FlutterRoot,
        [Parameter(Mandatory = $true)][string]$AndroidSdkRoot
    )
    $flNorm = (Normalize-DirectoryPath -Path $FlutterRoot).ToLowerInvariant()
    $sdkNorm = (Normalize-DirectoryPath -Path $AndroidSdkRoot).ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($flNorm) -or [string]::IsNullOrWhiteSpace($sdkNorm)) {
        return [PSCustomObject]@{ Valid = $true; Error = "" }
    }
    $flChild = if ($flNorm.EndsWith("\")) { "${flNorm}flutter" } else { "$flNorm\flutter" }
    $sdkPrefix = if ($sdkNorm.EndsWith("\")) { $sdkNorm } else { "$sdkNorm\" }
    $flChildPrefix = "$flChild\"

    if ($sdkNorm -eq $flNorm -or $sdkNorm -eq $flChild -or $flChild.StartsWith($sdkPrefix) -or $sdkNorm.StartsWith($flChildPrefix)) {
        return [PSCustomObject]@{
            Valid = $false
            Error = "Flutter Root and Android SDK cannot be the same or nested inside each other (Android SDK extraction replaces its target folder)."
        }
    }
    return [PSCustomObject]@{ Valid = $true; Error = "" }
}

function ConvertTo-VersionParts {
    param([AllowEmptyString()][string]$VersionString)
    if ([string]::IsNullOrWhiteSpace($VersionString)) { return @() }
    $clean = $VersionString.Trim()
    if ($clean -match '(\d+(?:\.\d+){0,3})') {
        $numPart = $Matches[1]
        return @($numPart -split '\.' | ForEach-Object { [int]$_ })
    }
    return @()
}

function Compare-SemanticVersion {
    param(
        [AllowEmptyString()][string]$Left = "",
        [AllowEmptyString()][string]$Right = ""
    )
    $lParts = @(ConvertTo-VersionParts -VersionString $Left)
    $rParts = @(ConvertTo-VersionParts -VersionString $Right)

    $maxLen = [Math]::Max($lParts.Count, $rParts.Count)
    for ($i = 0; $i -lt $maxLen; $i++) {
        $lv = if ($i -lt $lParts.Count) { $lParts[$i] } else { 0 }
        $rv = if ($i -lt $rParts.Count) { $rParts[$i] } else { 0 }
        if ($lv -lt $rv) { return -1 }
        if ($lv -gt $rv) { return 1 }
    }
    return 0
}

function Get-ParsedVersionFromName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $null }
    if ($Name -match '(\d+\.\d+(?:\.\d+){0,2})') {
        return $Matches[1]
    }
    return $null
}

function Read-TimedChoice {
    param(
        [Parameter(Mandatory = $true)][string]$Prompt,
        [Parameter(Mandatory = $true)][string[]]$ValidChoices,
        [Parameter(Mandatory = $true)][string]$DefaultChoice,
        [int]$TimeoutSeconds = 10,
        [switch]$NonInteractive
    )

    $upperValid = @($ValidChoices | ForEach-Object { $_.ToUpperInvariant() })
    $upperDefault = $DefaultChoice.ToUpperInvariant()

    if ($NonInteractive -or $TimeoutSeconds -le 0) {
        return $upperDefault
    }

    try {
        if ([Console]::IsInputRedirected) {
            return $upperDefault
        }
    } catch {
        return $upperDefault
    }

    $choicesText = ($upperValid -join "/")
    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSeconds)
    $lastSec = -1

    while ([DateTime]::UtcNow -lt $deadline) {
        $remaining = [int][Math]::Ceiling(($deadline - [DateTime]::UtcNow).TotalSeconds)
        if ($remaining -ne $lastSec) {
            $lastSec = $remaining
            Write-Host -NoNewline ("`r{0} [{1}] (default: {2} in {3,2}s): " -f $Prompt, $choicesText, $upperDefault, $remaining) -ForegroundColor Yellow
        }

        if ([Console]::KeyAvailable) {
            $keyInfo = [Console]::ReadKey($true)
            if ($keyInfo.Key -eq [ConsoleKey]::Enter) {
                Write-Host $upperDefault -ForegroundColor Cyan
                return $upperDefault
            }
            $ch = $keyInfo.KeyChar.ToString().ToUpperInvariant()
            if ($upperValid -contains $ch) {
                Write-Host $ch -ForegroundColor Cyan
                return $ch
            }
        }
        Start-Sleep -Milliseconds 100
    }

    Write-Host ("{0} (timeout)" -f $upperDefault) -ForegroundColor DarkYellow
    return $upperDefault
}

function Get-UserElevationType {
    <#
    .SYNOPSIS
        Returns Full (elevated admin), Limited (split-token admin, can self-elevate as same user),
        or Default (standard non-admin user or UAC disabled).
    #>
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        return "Full"
    }

    try {
        if (-not ("FlutterSetup.NativeToken" -as [type])) {
            Add-Type -Namespace "FlutterSetup" -Name "NativeToken" -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("advapi32.dll", SetLastError = true)]
public static extern bool GetTokenInformation(
    System.IntPtr TokenHandle,
    int TokenInformationClass,
    out int TokenInformation,
    int TokenInformationLength,
    out int ReturnLength);
"@ -ErrorAction Stop
        }

        $elevationType = 0
        $retLen = 0
        # TokenElevationType = 18; 1 = Default, 2 = Full, 3 = Limited
        $ok = [FlutterSetup.NativeToken]::GetTokenInformation($identity.Token, 18, [ref]$elevationType, 4, [ref]$retLen)
        if ($ok) {
            switch ($elevationType) {
                2 { return "Full" }
                3 { return "Limited" }
                default { return "Default" }
            }
        }
    } catch {
        # Fallback if P/Invoke is blocked
    }
    return "Default"
}

function Format-QuotedArgument {
    param([string]$Arg)
    if ($null -eq $Arg) { return '""' }
    if ($Arg -eq "") { return '""' }
    if ($Arg -notmatch '[\s"]') { return $Arg }
    # Escape backslashes before double quotes and trailing backslashes
    $escaped = $Arg -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Invoke-ExternalProcess {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [string]$RawArguments = "",
        [string]$WorkingDirectory = "",
        [int]$TimeoutSeconds = 0,
        [switch]$Elevate,
        [switch]$Hidden
    )

    $argString = if (-not [string]::IsNullOrEmpty($RawArguments)) {
        $RawArguments
    } else {
        ($ArgumentList | ForEach-Object { Format-QuotedArgument $_ }) -join " "
    }

    if ($Elevate) {
        $spParams = @{
            FilePath = $FilePath
            PassThru = $true
            Verb     = "RunAs"
        }
        if (-not [string]::IsNullOrEmpty($argString)) { $spParams.ArgumentList = $argString }
        if (-not [string]::IsNullOrEmpty($WorkingDirectory)) { $spParams.WorkingDirectory = $WorkingDirectory }
        if ($Hidden) { $spParams.WindowStyle = "Hidden" }

        try {
            $proc = Start-Process @spParams
            if ($TimeoutSeconds -gt 0) {
                $exited = $proc.WaitForExit($TimeoutSeconds * 1000)
                if (-not $exited) {
                    try { $proc.Kill() } catch { }
                    return [PSCustomObject]@{ ExitCode = -1; StdOut = ""; StdErr = "Timed out after $TimeoutSeconds s"; TimedOut = $true; UacCancelled = $false }
                }
            } else {
                $proc.WaitForExit()
            }
            return [PSCustomObject]@{ ExitCode = $proc.ExitCode; StdOut = ""; StdErr = ""; TimedOut = $false; UacCancelled = $false }
        } catch [System.ComponentModel.Win32Exception] {
            if ($_.Exception.NativeErrorCode -eq 1223) {
                return [PSCustomObject]@{ ExitCode = 1223; StdOut = ""; StdErr = "UAC cancelled by user"; TimedOut = $false; UacCancelled = $true }
            }
            throw
        }
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $argString
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    if (-not [string]::IsNullOrEmpty($WorkingDirectory)) {
        $psi.WorkingDirectory = $WorkingDirectory
    }

    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    $p.Start() | Out-Null

    $stdOutTask = $p.StandardOutput.ReadToEndAsync()
    $stdErrTask = $p.StandardError.ReadToEndAsync()

    $timedOut = $false
    if ($TimeoutSeconds -gt 0) {
        if (-not $p.WaitForExit($TimeoutSeconds * 1000)) {
            $timedOut = $true
            try { $p.Kill() } catch { }
        }
    } else {
        $p.WaitForExit()
    }

    $outText = ""
    $errText = ""
    try { $outText = $stdOutTask.GetAwaiter().GetResult() } catch { }
    try { $errText = $stdErrTask.GetAwaiter().GetResult() } catch { }

    return [PSCustomObject]@{
        ExitCode     = if ($timedOut) { -1 } else { $p.ExitCode }
        StdOut       = $outText
        StdErr       = $errText
        TimedOut     = $timedOut
        UacCancelled = $false
    }
}

function Invoke-BatchCommand {
    <#
    .SYNOPSIS
        Safely runs a .bat/.cmd file via cmd.exe /s /c with outer quotes so BOTH
        the batch path AND any arguments may contain spaces without cmd.exe stripping quotes.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$BatchPath,
        [string[]]$ArgumentList = @(),
        [string]$WorkingDirectory = "",
        [int]$TimeoutSeconds = 0
    )
    $quotedArgs = ($ArgumentList | ForEach-Object { Format-QuotedArgument $_ }) -join " "
    $inner = if ([string]::IsNullOrEmpty($quotedArgs)) {
        "`"$BatchPath`""
    } else {
        "`"$BatchPath`" $quotedArgs"
    }
    return Invoke-ExternalProcess -FilePath "cmd.exe" -RawArguments "/s /c `"$inner`"" -WorkingDirectory $WorkingDirectory -TimeoutSeconds $TimeoutSeconds
}

function Reset-CreatedPaths {
    $script:CreatedPaths.Clear()
}

function Register-CreatedPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not $script:CreatedPaths.Contains($Path)) {
        $script:CreatedPaths.Add($Path)
    }
}

function Ensure-TrackedDirectory {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
        Register-CreatedPath -Path $Path
        return $true
    }
    return $false
}

function Invoke-SetupRollback {
    if ($script:CreatedPaths.Count -eq 0) { return }
    Write-SetupLog -Message "Rolling back newly created directories..." -Level WARN
    $items = $script:CreatedPaths.ToArray()
    [Array]::Reverse($items)
    foreach ($dir in $items) {
        if (Test-Path $dir) {
            Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
            Write-SetupLog -Message "Removed: $dir" -Level WARN
        }
    }
    $script:CreatedPaths.Clear()
}

function Test-DirectoryWritable {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path $Path)) { return $false }
    $probe = Join-Path $Path (".write_probe_" + [guid]::NewGuid().ToString("N"))
    try {
        [System.IO.File]::WriteAllText($probe, "ok")
        Remove-Item -Path $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        return $false
    }
}

function Remove-DirectoryForce {
    <#
    .SYNOPSIS
        Reliably deletes directories even when nested paths exceed Windows MAX_PATH (260 chars),
        such as Gradle's docs\kotlin-dsl\ documentation tree.
    #>
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path $Path)) { return }
    Remove-Item -Path $Path -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path $Path) {
        $emptyTmp = Join-Path $env:TEMP ("fsetup_clr_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
        try {
            New-Item -ItemType Directory -Path $emptyTmp -Force | Out-Null
            Invoke-ExternalProcess -FilePath "robocopy.exe" -RawArguments "`"$emptyTmp`" `"$Path`" /MIR /R:1 /W:1 /NFL /NDL /NJH /NJS /NP" | Out-Null
            Remove-Item -Path $Path -Recurse -Force -ErrorAction SilentlyContinue
        } finally {
            if (Test-Path $emptyTmp) { Remove-Item -Path $emptyTmp -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}
