#Requires -Version 5.1
<#
.SYNOPSIS
    Modern Zero-Dependency WPF Graphical Installer for Universal Flutter Setup.
    Pure ASCII PowerShell script (immune to PS 5.1 BOM/codepage issues); loads UTF-8
    layout from gui.xaml and localized Arabic strings from gui-strings.json explicitly.
#>
[CmdletBinding()]
param(
    [switch]$VerifyOnly
)

$ErrorActionPreference = "Stop"
$engineRoot = $PSScriptRoot

# Load built-in Windows WPF & FolderBrowserDialog assemblies (zero external dependencies)
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

# Load engine libs and components for live status inspection
foreach ($libFile in @("Common.ps1", "EnvVars.ps1", "Archive.ps1", "Download.ps1", "Sources.ps1", "Preflight.ps1")) {
    . (Join-Path $engineRoot "lib\$libFile")
}
foreach ($compFile in @("Git.ps1", "Flutter.ps1", "AndroidStudio.ps1", "AndroidSdk.ps1", "Gradle.ps1", "PubCache.ps1", "VSCode.ps1", "Licenses.ps1", "Emulator.ps1", "Registry.ps1")) {
    . (Join-Path $engineRoot "components\$compFile")
}

$packagesRoot = Resolve-PackagesDirectory -EngineRoot $engineRoot
$paths = Get-SafeInstallPaths
$elevationType = Get-UserElevationType
$hasLocalFlutter = (@(Get-LocalPackageCandidates -BasePath $packagesRoot -Patterns @("flutter*.zip", "flutter*.rar", "flutter*.7z", "flutter*.tar.gz")).Count -gt 0)

# Load UTF-8 XAML and UI strings explicitly (works identically with or without BOM)
$xamlText = [System.IO.File]::ReadAllText((Join-Path $engineRoot "gui.xaml"), [System.Text.Encoding]::UTF8)
[xml]$xaml = $xamlText
$strings = [System.IO.File]::ReadAllText((Join-Path $engineRoot "gui-strings.json"), [System.Text.Encoding]::UTF8) | ConvertFrom-Json

$reader = New-Object System.Xml.XmlNodeReader $xaml
$window = [Windows.Markup.XamlReader]::Load($reader)

if ($VerifyOnly) {
    Write-Output "WPF_XAML_VALID"
    exit 0
}

# Bind controls
$envInfoText      = $window.FindName("EnvInfoText")
$pathInfoText     = $window.FindName("PathInfoText")
$chkOffline       = $window.FindName("ChkOffline")
$chkUpdates       = $window.FindName("ChkCheckUpdates")
$chkUpdateFlag    = $window.FindName("ChkUpdate")
$chkForceFlag     = $window.FindName("ChkForce")
$txtFlutterRoot   = $window.FindName("TxtFlutterRoot")
$txtSdkRoot       = $window.FindName("TxtSdkRoot")
$btnBrowseFlutter = $window.FindName("BtnBrowseFlutter")
$btnBrowseSdk     = $window.FindName("BtnBrowseSdk")
$cmbPathScope     = $window.FindName("CmbPathScope")
$cmbMode          = $window.FindName("CmbMode")
$btnPresetAll     = $window.FindName("BtnPresetAll")
$btnPresetNoEmu   = $window.FindName("BtnPresetNoEmu")
$btnPresetLite    = $window.FindName("BtnPresetLite")
$compPanel        = $window.FindName("ComponentsPanel")
$logBox           = $window.FindName("LogBox")
$statusBadge      = $window.FindName("StatusBadge")
$progressLabel    = $window.FindName("ProgressLabel")
$progressPct      = $window.FindName("ProgressPct")
$mainProgress     = $window.FindName("MainProgress")
$btnInstall       = $window.FindName("BtnInstall")
$btnDryRun        = $window.FindName("BtnDryRun")
$btnCopyCmds      = $window.FindName("BtnCopyCmds")
$btnOpenLogs      = $window.FindName("BtnOpenLogs")

$pkgLabel = if ($hasLocalFlutter) { "Local Kit Ready" } else { "Online Needed" }
$envInfoText.Text = "Elevation: $elevationType | Packages: $pkgLabel"
$pathInfoText.Text = "Flutter: $($paths.FlutterRoot)\flutter"
$txtFlutterRoot.Text = $paths.FlutterRoot
$txtSdkRoot.Text = $paths.AndroidSdkRoot

# Default to fast Offline mode when local kit is present
$chkOffline.IsChecked = $hasLocalFlutter
$chkUpdates.IsChecked = (-not $hasLocalFlutter)
$chkOffline.Add_Checked({ $chkUpdates.IsChecked = $false })
$chkUpdates.Add_Checked({ $chkOffline.IsChecked = $false })

# Folder browse dialogs
$btnBrowseFlutter.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $strings.BrowseFlutter
    $dlg.SelectedPath = $txtFlutterRoot.Text
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtFlutterRoot.Text = $dlg.SelectedPath
        $pathInfoText.Text = "Flutter: $($dlg.SelectedPath)\flutter"
    }
})
$btnBrowseSdk.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $strings.BrowseSdk
    $dlg.SelectedPath = $txtSdkRoot.Text
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtSdkRoot.Text = $dlg.SelectedPath
    }
})

# Populate component checklist with live detected status
$ctxInspect = [PSCustomObject]@{
    ScriptPath = $packagesRoot
    Paths      = $paths
    Mode       = "Offline"
}
$components = @(Get-AllSetupComponents)
$compCheckboxes = @{}

foreach ($comp in $components) {
    $tRes = & $comp.Test $ctxInspect
    $badge = if ($tRes.State -eq "Healthy") { "[OK]" } else { "[Install]" }
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = "$badge $($comp.DisplayName)"
    $cb.IsChecked = $true
    if ($comp.Required) {
        $cb.IsEnabled = $false
        $cb.ToolTip = $strings.RequiredTooltip
    }
    if ($tRes.State -eq "Healthy") {
        $cb.Foreground = [System.Windows.Media.Brushes]::LightGreen
        $cb.ToolTip = $tRes.Detail
    }
    $compPanel.Children.Add($cb) | Out-Null
    $compCheckboxes[$comp.Name] = $cb
}

# Quick Preset buttons
$btnPresetAll.Add_Click({
    foreach ($kv in $compCheckboxes.GetEnumerator()) { $kv.Value.IsChecked = $true }
})
$btnPresetNoEmu.Add_Click({
    foreach ($kv in $compCheckboxes.GetEnumerator()) {
        $kv.Value.IsChecked = ($kv.Key -ne "Emulator")
    }
})
$btnPresetLite.Add_Click({
    foreach ($kv in $compCheckboxes.GetEnumerator()) {
        $kv.Value.IsChecked = ($kv.Key -notin @("AndroidStudio", "Emulator"))
    }
})

# Async process runner with live log streaming
$script:ActiveProcess = $null
$script:ActiveEventNames = @()
$script:OutputQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(200)

$script:Timer.Add_Tick({
    $line = $null
    while ($script:OutputQueue.TryDequeue([ref]$line)) {
        $logBox.AppendText("$line`r`n")
        $logBox.ScrollToEnd()
        if ($line -match 'Stage 1/2') { $mainProgress.Value = 15; $progressPct.Text = "15%"; $progressLabel.Text = $strings.Stage1 }
        elseif ($line -match 'Stage 2/2') { $mainProgress.Value = 35; $progressPct.Text = "35%"; $progressLabel.Text = $strings.Stage2 }
        elseif ($line -match 'Installing ') {
            if ($mainProgress.Value -lt 85) { $mainProgress.Value += 8; $progressPct.Text = "$([int]$mainProgress.Value)%" }
            $progressLabel.Text = $line
        }
        elseif ($line -match 'Setup Summary') { $mainProgress.Value = 92; $progressPct.Text = "92%"; $progressLabel.Text = $strings.Summary }
    }

    if ($script:ActiveProcess -and $script:ActiveProcess.HasExited) {
        $trailing = $null
        while ($script:OutputQueue.TryDequeue([ref]$trailing)) {
            $logBox.AppendText("$trailing`r`n")
            $logBox.ScrollToEnd()
        }
        $script:Timer.Stop()
        foreach ($evName in $script:ActiveEventNames) {
            Unregister-Event -SourceIdentifier $evName -ErrorAction SilentlyContinue
        }
        $script:ActiveEventNames = @()
        $code = $script:ActiveProcess.ExitCode
        $script:ActiveProcess = $null
        $btnInstall.IsEnabled = $true
        $btnDryRun.IsEnabled = $true

        if ($code -eq 0) {
            $mainProgress.Value = 100
            $progressPct.Text = "100%"
            $progressLabel.Text = $strings.DoneLabel
            $statusBadge.Text = $strings.DoneBadge
            $statusBadge.Foreground = [System.Windows.Media.Brushes]::LightGreen
        } else {
            $progressLabel.Text = ($strings.ErrLabel -f $code)
            $statusBadge.Text = $strings.ErrBadge
            $statusBadge.Foreground = [System.Windows.Media.Brushes]::OrangeRed
        }
    }
})

function Start-SetupRun {
    param([switch]$IsDryRun)
    if ($script:ActiveProcess) { return }

    $logBox.Clear()
    $mainProgress.Value = 5
    $progressPct.Text = "5%"
    $statusBadge.Text = if ($IsDryRun) { $strings.DryRunBadge } else { $strings.InstallingBadge }
    $statusBadge.Foreground = [System.Windows.Media.Brushes]::DeepSkyBlue
    $btnInstall.IsEnabled = $false
    $btnDryRun.IsEnabled = $false

    $setupScript = Join-Path $engineRoot "setup.ps1"
    $argList = New-Object System.Collections.Generic.List[string]
    $argList.Add("-NoProfile")
    $argList.Add("-ExecutionPolicy")
    $argList.Add("Bypass")
    $argList.Add("-File")
    $argList.Add("`"$setupScript`"")
    $argList.Add("-NonInteractive")

    if ($chkOffline.IsChecked) { $argList.Add("-Offline") }
    if ($chkUpdateFlag.IsChecked) { $argList.Add("-Update") }
    if ($chkForceFlag.IsChecked) { $argList.Add("-Force") }
    if ($IsDryRun) { $argList.Add("-DryRun") }

    $scopeVal = if ($cmbPathScope.SelectedIndex -eq 1) { "Machine" } else { "User" }
    $modeVal = if ($cmbMode.SelectedIndex -eq 1) { "Official" } else { "Offline" }
    $argList.Add("-PathScope"); $argList.Add($scopeVal)
    $argList.Add("-Mode"); $argList.Add($modeVal)

    $flRootClean = $txtFlutterRoot.Text.Trim().TrimEnd('\')
    if (-not [string]::IsNullOrWhiteSpace($flRootClean)) {
        $argList.Add("-FlutterRoot"); $argList.Add("`"$flRootClean`"")
    }
    $sdkRootClean = $txtSdkRoot.Text.Trim().TrimEnd('\')
    if (-not [string]::IsNullOrWhiteSpace($sdkRootClean)) {
        $argList.Add("-AndroidSdkRoot"); $argList.Add("`"$sdkRootClean`"")
    }

    $skipped = @()
    foreach ($kv in $compCheckboxes.GetEnumerator()) {
        if (-not $kv.Value.IsChecked) { $skipped += $kv.Key }
    }
    if ($skipped.Count -gt 0) {
        $argList.Add("-Skip")
        $argList.Add(($skipped -join ","))
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = ($argList -join " ")
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $proc.EnableRaisingEvents = $true

    $evOut = Register-ObjectEvent -InputObject $proc -EventName OutputDataReceived -MessageData $script:OutputQueue -Action {
        if ($null -ne $EventArgs.Data) { $Event.MessageData.Enqueue($EventArgs.Data) }
    }
    $evErr = Register-ObjectEvent -InputObject $proc -EventName ErrorDataReceived -MessageData $script:OutputQueue -Action {
        if ($null -ne $EventArgs.Data) { $Event.MessageData.Enqueue($EventArgs.Data) }
    }
    $script:ActiveEventNames = @($evOut.Name, $evErr.Name)

    $proc.Start() | Out-Null
    $proc.BeginOutputReadLine()
    $proc.BeginErrorReadLine()
    $script:ActiveProcess = $proc
    $script:Timer.Start()
}

$btnInstall.Add_Click({ Start-SetupRun })
$btnDryRun.Add_Click({ Start-SetupRun -IsDryRun })

$btnCopyCmds.Add_Click({
    $cmds = "flutter create --offline my_app`r`ncd my_app`r`nflutter build apk --debug --no-pub"
    [System.Windows.Clipboard]::SetText($cmds)
    $progressLabel.Text = $strings.CopiedLabel
})

$btnOpenLogs.Add_Click({
    $logDir = Join-Path $env:LOCALAPPDATA "FlutterSetup\logs"
    if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    Start-Process -FilePath "explorer.exe" -ArgumentList $logDir
})

$window.Add_Closing({
    param($s, $e)
    if ($script:ActiveProcess -and -not $script:ActiveProcess.HasExited) {
        $choice = [System.Windows.MessageBox]::Show(
            "Installation is currently in progress. Stop and close?",
            "Universal Flutter Installer",
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Warning
        )
        if ($choice -ne [System.Windows.MessageBoxResult]::Yes) {
            $e.Cancel = $true
            return
        }
        try { $script:ActiveProcess.Kill() } catch { }
    }
    $script:Timer.Stop()
    foreach ($evName in $script:ActiveEventNames) {
        Unregister-Event -SourceIdentifier $evName -ErrorAction SilentlyContinue
    }
})

$window.ShowDialog() | Out-Null
