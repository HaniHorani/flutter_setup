#Requires -Version 5.1
<#
.SYNOPSIS
    Registry-safe environment variable and PATH management (preserves REG_EXPAND_SZ).
#>

function Get-EnvRegistryTarget {
    param(
        [ValidateSet("User", "Machine")]
        [string]$Scope = "User"
    )
    if ($Scope -eq "Machine") {
        return [PSCustomObject]@{
            Hive   = "LocalMachine"
            SubKey = "SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
        }
    }
    return [PSCustomObject]@{
        Hive   = "CurrentUser"
        SubKey = "Environment"
    }
}

function Get-RegistryRootKey {
    param([ValidateSet("CurrentUser", "LocalMachine")][string]$Hive)
    if ($Hive -eq "LocalMachine") { return [Microsoft.Win32.Registry]::LocalMachine }
    return [Microsoft.Win32.Registry]::CurrentUser
}

function Get-RegistryPathValue {
    param(
        [ValidateSet("CurrentUser", "LocalMachine")][string]$Hive,
        [Parameter(Mandatory = $true)][string]$SubKey,
        [string]$ValueName = "Path"
    )
    $root = Get-RegistryRootKey -Hive $Hive
    $rk = $root.OpenSubKey($SubKey, $false)
    if (-not $rk) { return "" }
    try {
        $val = $rk.GetValue($ValueName, "", [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($null -eq $val) { return "" }
        return [string]$val
    } finally {
        $rk.Close()
    }
}

function Set-RegistryPathValue {
    param(
        [ValidateSet("CurrentUser", "LocalMachine")][string]$Hive,
        [Parameter(Mandatory = $true)][string]$SubKey,
        [string]$ValueName = "Path",
        [AllowEmptyString()][string]$Value
    )
    $root = Get-RegistryRootKey -Hive $Hive
    $rk = $root.CreateSubKey($SubKey)
    try {
        $rk.SetValue($ValueName, $Value, [Microsoft.Win32.RegistryValueKind]::ExpandString)
    } finally {
        $rk.Close()
    }
}

function Get-NormalizedPathKey {
    param([string]$Entry)
    return $Entry.Trim().TrimEnd('\').ToLowerInvariant()
}

function Merge-PathEntries {
    param(
        [AllowEmptyString()][string]$CurrentRawPath,
        [string[]]$EntriesToAdd = @(),
        [switch]$RequireExisting
    )
    $ordered = New-Object System.Collections.Generic.List[string]
    $seen = New-Object System.Collections.Generic.HashSet[string]

    if (-not [string]::IsNullOrWhiteSpace($CurrentRawPath)) {
        foreach ($part in ($CurrentRawPath -split ';')) {
            if ([string]::IsNullOrWhiteSpace($part)) { continue }
            $trimmed = $part.Trim().TrimEnd('\')
            $key = Get-NormalizedPathKey -Entry $trimmed
            if ($seen.Add($key)) {
                $ordered.Add($trimmed)
            }
        }
    }

    $added = New-Object System.Collections.Generic.List[string]
    foreach ($entry in $EntriesToAdd) {
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        $trimmed = $entry.Trim().TrimEnd('\')
        if ($RequireExisting -and -not (Test-Path $trimmed)) { continue }
        $key = Get-NormalizedPathKey -Entry $trimmed
        if ($seen.Add($key)) {
            $ordered.Add($trimmed)
            $added.Add($trimmed)
        }
    }

    return [PSCustomObject]@{
        MergedPath = ($ordered -join ';')
        Added      = $added.ToArray()
    }
}

function Remove-PathEntriesMatching {
    param(
        [AllowEmptyString()][string]$CurrentRawPath,
        [Parameter(Mandatory = $true)][string]$Pattern
    )
    if ([string]::IsNullOrWhiteSpace($CurrentRawPath)) { return "" }
    $kept = New-Object System.Collections.Generic.List[string]
    foreach ($part in ($CurrentRawPath -split ';')) {
        if ([string]::IsNullOrWhiteSpace($part)) { continue }
        $trimmed = $part.Trim().TrimEnd('\')
        if ($trimmed.ToLowerInvariant() -notlike $Pattern.ToLowerInvariant()) {
            $kept.Add($trimmed)
        }
    }
    return ($kept -join ';')
}

function Add-RegistryPathEntries {
    param(
        [Parameter(Mandatory = $true)][string[]]$Entries,
        [ValidateSet("User", "Machine")][string]$Scope = "User",
        [switch]$RequireExisting
    )
    $target = Get-EnvRegistryTarget -Scope $Scope
    $raw = Get-RegistryPathValue -Hive $target.Hive -SubKey $target.SubKey -ValueName "Path"
    $merged = Merge-PathEntries -CurrentRawPath $raw -EntriesToAdd $Entries -RequireExisting:$RequireExisting

    if ($merged.Added.Count -gt 0) {
        Set-RegistryPathValue -Hive $target.Hive -SubKey $target.SubKey -ValueName "Path" -Value $merged.MergedPath
    }
    # Always sync entries into current process PATH so subsequent commands in this session find them immediately
    $procMerged = Merge-PathEntries -CurrentRawPath $env:Path -EntriesToAdd $Entries -RequireExisting:$RequireExisting
    $env:Path = $procMerged.MergedPath
    return $merged.Added
}

function Remove-RegistryPathEntries {
    param(
        [Parameter(Mandatory = $true)][string]$Pattern,
        [ValidateSet("User", "Machine")][string]$Scope = "User"
    )
    $target = Get-EnvRegistryTarget -Scope $Scope
    $raw = Get-RegistryPathValue -Hive $target.Hive -SubKey $target.SubKey -ValueName "Path"
    $cleaned = Remove-PathEntriesMatching -CurrentRawPath $raw -Pattern $Pattern
    if ($cleaned -ne $raw) {
        Set-RegistryPathValue -Hive $target.Hive -SubKey $target.SubKey -ValueName "Path" -Value $cleaned
    }
}

function Set-SetupEnvVar {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$Value,
        [ValidateSet("User", "Machine")][string]$Scope = "User"
    )
    $target = Get-EnvRegistryTarget -Scope $Scope
    $root = Get-RegistryRootKey -Hive $target.Hive
    $rk = $root.CreateSubKey($target.SubKey)
    try {
        $kind = if ($Value -match '%[^%]+%') {
            [Microsoft.Win32.RegistryValueKind]::ExpandString
        } else {
            [Microsoft.Win32.RegistryValueKind]::String
        }
        $rk.SetValue($Name, $Value, $kind)
    } finally {
        $rk.Close()
    }
    Set-Item -Path ("Env:\" + $Name) -Value $Value
}

function Send-EnvironmentChangeBroadcast {
    try {
        if (-not ("FlutterSetup.NativeEnvBroadcast" -as [type])) {
            Add-Type -Namespace "FlutterSetup" -Name "NativeEnvBroadcast" -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Auto)]
public static extern System.IntPtr SendMessageTimeout(
    System.IntPtr hWnd,
    uint Msg,
    System.UIntPtr wParam,
    string lParam,
    uint fuFlags,
    uint uTimeout,
    out System.UIntPtr lpdwResult);
"@ -ErrorAction Stop
        }
        $result = [System.UIntPtr]::Zero
        [FlutterSetup.NativeEnvBroadcast]::SendMessageTimeout(
            [System.IntPtr]0xffff,
            0x001A,
            [System.UIntPtr]::Zero,
            "Environment",
            2,
            2000,
            [ref]$result
        ) | Out-Null
    } catch {
        # Best-effort broadcast
    }
}
