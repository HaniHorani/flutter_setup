#Requires -Version 5.1
<#
.SYNOPSIS
    Kernel Tech - Modern Zero-Dependency WPF Graphical Installer for Universal Flutter Setup.
    Pure ASCII PowerShell script; loads layout from gui.xaml and strings from gui-strings.json.
    Guarantees clean exit (single-instance Mutex + taskkill /T /F + Dispatcher shutdown + Environment::Exit).
#>
[CmdletBinding()]
param(
    [switch]$VerifyOnly,
    [string]$RenderScreenshotPath = ""
)

$ErrorActionPreference = "Stop"
$engineRoot = $PSScriptRoot
$repoRoot = Split-Path -Parent (Split-Path -Parent $engineRoot)

# Load built-in Windows WPF & FolderBrowserDialog assemblies (zero external dependencies)
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

# Single-instance guard for interactive launches (prevents accidental duplicate hidden instances)
$script:InstanceMutex = $null
$script:OwnsMutex = $false
if (-not $VerifyOnly -and [string]::IsNullOrWhiteSpace($RenderScreenshotPath)) {
    $createdNew = $false
    $script:InstanceMutex = New-Object System.Threading.Mutex($true, "Local\KernelTech_FlutterInstaller_GUI", [ref]$createdNew)
    $script:OwnsMutex = $createdNew
    if (-not $createdNew) {
        [System.Windows.MessageBox]::Show(
            "Kernel Tech Flutter Installer is already running.",
            "Kernel Tech - Flutter Environment Installer",
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Information
        ) | Out-Null
        exit 0
    }
}

# Load engine libs and components for live status inspection
foreach ($libFile in @("Common.ps1", "EnvVars.ps1", "Archive.ps1", "Download.ps1", "Sources.ps1", "Preflight.ps1", "SelfUpdate.ps1")) {
    . (Join-Path $engineRoot "lib\$libFile")
}
foreach ($compFile in @("Git.ps1", "Flutter.ps1", "AndroidStudio.ps1", "AndroidSdk.ps1", "Gradle.ps1", "PubCache.ps1", "VSCode.ps1", "Licenses.ps1", "Emulator.ps1", "Registry.ps1")) {
    . (Join-Path $engineRoot "components\$compFile")
}

$packagesRoot = Resolve-PackagesDirectory -EngineRoot $engineRoot
$paths = Get-SafeInstallPaths
$elevationType = Get-UserElevationType
$hasLocalFlutter = (@(Get-LocalPackageCandidates -BasePath $packagesRoot -Patterns @("flutter*.zip", "flutter*.rar", "flutter*.7z", "flutter*.tar.gz")).Count -gt 0)

# Load UTF-8 XAML and UI strings explicitly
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
$brandLogoFrame   = $window.FindName("BrandLogoFrame")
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
$statusPill       = $window.FindName("StatusPill")
$statusBadge      = $window.FindName("StatusBadge")
$progressLabel    = $window.FindName("ProgressLabel")
$progressPct      = $window.FindName("ProgressPct")
$mainProgress     = $window.FindName("MainProgress")
$btnInstall       = $window.FindName("BtnInstall")
$btnDryRun        = $window.FindName("BtnDryRun")
$btnSelfUpdate    = $window.FindName("BtnSelfUpdate")
$btnCopyCmds      = $window.FindName("BtnCopyCmds")
$btnOpenLogs      = $window.FindName("BtnOpenLogs")
$validationBanner = $window.FindName("ValidationBanner")

# Load Kernel Tech logo into rounded header emblem and Window taskbar icon (memory-cached so file is never locked)
function New-CachedBitmapImage {
    param([string]$ImagePath)
    if (-not (Test-Path $ImagePath)) { return $null }
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit()
    $bi.UriSource = New-Object System.Uri($ImagePath, [System.UriKind]::Absolute)
    $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
    $bi.EndInit()
    $bi.Freeze()
    return $bi
}

$logoFile = Join-Path $engineRoot "assets\kernel_tech_logo.jpg"
$iconFile = Join-Path $engineRoot "assets\kernel_tech_icon.png"
$logoImg = New-CachedBitmapImage -ImagePath $logoFile
if ($logoImg -and $brandLogoFrame) {
    $imgBrush = New-Object System.Windows.Media.ImageBrush($logoImg)
    $imgBrush.Stretch = [System.Windows.Media.Stretch]::UniformToFill
    $brandLogoFrame.Background = $imgBrush
}
$iconImg = New-CachedBitmapImage -ImagePath $iconFile
if ($iconImg) {
    $window.Icon = $iconImg
}

$brushConverter = New-Object System.Windows.Media.BrushConverter
$pkgLabel = if ($hasLocalFlutter) { "Offline Kit Ready" } else { "Online Download" }
$envInfoText.Text = "Privileges: $elevationType  |  Kit: $pkgLabel"
$pathInfoText.Text = "Target: $($paths.FlutterRoot)\flutter"
$txtFlutterRoot.Text = $paths.FlutterRoot
$txtSdkRoot.Text = $paths.AndroidSdkRoot

# Default to fast Offline mode when local kit is present (RadioButton group enforces single selection)
$chkOffline.IsChecked = $hasLocalFlutter
$chkUpdates.IsChecked = (-not $hasLocalFlutter)

# Folder browse dialogs
$btnBrowseFlutter.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $strings.BrowseFlutter
    $dlg.SelectedPath = $txtFlutterRoot.Text
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtFlutterRoot.Text = $dlg.SelectedPath
        $pathInfoText.Text = "Target: $($dlg.SelectedPath)\flutter"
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

# Populate component rows (CheckBox on left + clean status pill on right)
$ctxInspect = [PSCustomObject]@{
    ScriptPath = $packagesRoot
    Paths      = $paths
    Mode       = "Offline"
}
$components = @(Get-AllSetupComponents)
$compCheckboxes = @{}

foreach ($comp in $components) {
    $tRes = & $comp.Test $ctxInspect
    $isHealthy = ($tRes.State -eq "Healthy")

    $row = New-Object System.Windows.Controls.DockPanel
    $row.Margin = New-Object System.Windows.Thickness(0, 1.5, 4, 1.5)

    $pill = New-Object System.Windows.Controls.Border
    $pill.CornerRadius = New-Object System.Windows.CornerRadius(9)
    $pill.Padding = New-Object System.Windows.Thickness(8, 2, 8, 2)
    $pill.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [System.Windows.Controls.DockPanel]::SetDock($pill, [System.Windows.Controls.Dock]::Right)

    $pillText = New-Object System.Windows.Controls.TextBlock
    $pillText.FontSize = 10.5
    $pillText.FontWeight = [System.Windows.FontWeights]::SemiBold

    if ($isHealthy) {
        $pill.Background = $brushConverter.ConvertFromString("#064E3B")
        $pillText.Foreground = $brushConverter.ConvertFromString("#34D399")
        $pillText.Text = "Installed"
    } else {
        $pill.Background = $brushConverter.ConvertFromString("#0E2A47")
        $pillText.Foreground = $brushConverter.ConvertFromString("#22D3EE")
        $pillText.Text = "Install"
    }
    $pill.Child = $pillText

    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $comp.DisplayName
    $cb.IsChecked = $true
    if ($comp.Required) {
        $cb.IsEnabled = $false
        $cb.ToolTip = $strings.RequiredTooltip
    } elseif ($tRes.Detail) {
        $cb.ToolTip = $tRes.Detail
    }

    $row.Children.Add($pill) | Out-Null
    $row.Children.Add($cb) | Out-Null
    $compPanel.Children.Add($row) | Out-Null
    $compCheckboxes[$comp.Name] = $cb
}

# Off-screen screenshot render mode for automated visual QA
if (-not [string]::IsNullOrWhiteSpace($RenderScreenshotPath)) {
    $window.ShowInTaskbar = $false
    $window.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
    $window.Left = -30000
    $window.Top = -30000
    $window.Show()
    $window.UpdateLayout()
    Start-Sleep -Milliseconds 300
    $w = [int]$window.ActualWidth
    $h = [int]$window.ActualHeight
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($window)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [System.IO.File]::Open($RenderScreenshotPath, [System.IO.FileMode]::Create)
    try { $enc.Save($fs) } finally { $fs.Close() }
    $window.Close()
    Write-Output "SCREENSHOT_SAVED:$RenderScreenshotPath"
    exit 0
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

function Stop-ProcessTree {
    param([int]$ProcessId)
    if ($ProcessId -le 0) { return }
    try {
        # /T kills the ENTIRE child process tree (cmd.exe, WinRAR.exe, robocopy.exe, flutter.bat)
        Start-Process -FilePath "taskkill.exe" -ArgumentList "/PID $ProcessId /T /F" -WindowStyle Hidden -Wait -ErrorAction SilentlyContinue
    } catch { }
}

# Async process runner with live log streaming
$script:ActiveProcess = $null
$script:ActiveRunIsDryRun = $false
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
        $btnSelfUpdate.IsEnabled = $true

        if ($code -eq 0) {
            $mainProgress.Value = 100
            $progressPct.Text = "100%"
            if ($script:ActiveRunIsDryRun) {
                $progressLabel.Text = $strings.DryRunDoneLabel
                $statusBadge.Text = $strings.DryRunDoneBadge
                $statusPill.Background = $brushConverter.ConvertFromString("#0E2A47")
                $statusBadge.Foreground = $brushConverter.ConvertFromString("#22D3EE")
            } else {
                $progressLabel.Text = $strings.DoneLabel
                $statusBadge.Text = $strings.DoneBadge
                $statusPill.Background = $brushConverter.ConvertFromString("#064E3B")
                $statusBadge.Foreground = $brushConverter.ConvertFromString("#34D399")
            }
        } else {
            $progressLabel.Text = ($strings.ErrLabel -f $code)
            $statusBadge.Text = $strings.ErrBadge
            $statusPill.Background = $brushConverter.ConvertFromString("#7F1D1D")
            $statusBadge.Foreground = $brushConverter.ConvertFromString("#FCA5A5")
        }
    }
})

function Start-SetupRun {
    param([switch]$IsDryRun)
    if ($script:ActiveProcess) { return }

    # Upfront input validation before spawning setup.ps1
    $validationBanner.Visibility = [System.Windows.Visibility]::Collapsed
    $validationBanner.Text = ""
    foreach ($field in @(
        @{ Label = "Flutter Root"; Text = $txtFlutterRoot.Text },
        @{ Label = "Android SDK";  Text = $txtSdkRoot.Text }
    )) {
        $vRes = Test-ValidInstallPath -Path $field.Text
        if (-not $vRes.Valid) {
            $msg = "$($field.Label): $($vRes.Error)"
            $validationBanner.Text = $msg
            $validationBanner.Foreground = $brushConverter.ConvertFromString("#FCA5A5")
            $validationBanner.Visibility = [System.Windows.Visibility]::Visible
            $progressLabel.Text = $msg
            $statusBadge.Text = $strings.InvalidInputBadge
            $statusPill.Background = $brushConverter.ConvertFromString("#7F1D1D")
            $statusBadge.Foreground = $brushConverter.ConvertFromString("#FCA5A5")
            $logBox.Text = "[FAIL] $msg`r`n"
            return
        }
        if ($vRes.Warning) {
            $validationBanner.Text = "$($field.Label) warning: $($vRes.Warning)"
            $validationBanner.Foreground = $brushConverter.ConvertFromString("#FCD34D")
            $validationBanner.Visibility = [System.Windows.Visibility]::Visible
        }
    }

    $script:ActiveRunIsDryRun = $IsDryRun.IsPresent
    $logBox.Clear()
    $mainProgress.Value = 5
    $progressPct.Text = "5%"
    $statusBadge.Text = if ($IsDryRun) { $strings.DryRunBadge } else { $strings.InstallingBadge }
    $statusPill.Background = $brushConverter.ConvertFromString("#0E2A47")
    $statusBadge.Foreground = $brushConverter.ConvertFromString("#22D3EE")
    $btnInstall.IsEnabled = $false
    $btnDryRun.IsEnabled = $false
    $btnSelfUpdate.IsEnabled = $false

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

$btnSelfUpdate.Add_Click({
    if ($script:ActiveProcess) { return }
    $statusBadge.Text = $strings.UpdatingBadge
    $statusPill.Background = $brushConverter.ConvertFromString("#0E2A47")
    $statusBadge.Foreground = $brushConverter.ConvertFromString("#22D3EE")
    $logBox.AppendText("[STEP] Checking for Kernel Tech Installer updates (git pull --ff-only origin main)...`r`n")
    $logBox.ScrollToEnd()

    $res = Invoke-InstallerSelfUpdate -RepoRoot $repoRoot -Branch "main" -TimeoutSeconds 8
    $logBox.AppendText("[$($res.Status)] $($res.Message)`r`n")
    $logBox.ScrollToEnd()
    $progressLabel.Text = $res.Message
    if ($res.Updated) {
        $statusBadge.Text = "Updated"
        $statusPill.Background = $brushConverter.ConvertFromString("#064E3B")
        $statusBadge.Foreground = $brushConverter.ConvertFromString("#34D399")
    } else {
        $statusBadge.Text = "Ready"
        $statusPill.Background = $brushConverter.ConvertFromString("#064E3B")
        $statusBadge.Foreground = $brushConverter.ConvertFromString("#34D399")
    }
})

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
            "An operation is currently running. Stop all background tasks and close?",
            "Kernel Tech - Flutter Environment Installer",
            [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Warning
        )
        if ($choice -ne [System.Windows.MessageBoxResult]::Yes) {
            $e.Cancel = $true
            return
        }
        Stop-ProcessTree -ProcessId $script:ActiveProcess.Id
        $script:ActiveProcess = $null
    }
    $script:Timer.Stop()
    foreach ($evName in $script:ActiveEventNames) {
        Unregister-Event -SourceIdentifier $evName -ErrorAction SilentlyContinue
    }
    $script:ActiveEventNames = @()
})

try {
    $window.ShowDialog() | Out-Null
} finally {
    if ($script:ActiveProcess -and -not $script:ActiveProcess.HasExited) {
        Stop-ProcessTree -ProcessId $script:ActiveProcess.Id
    }
    if ($script:Timer) { $script:Timer.Stop() }
    foreach ($evName in $script:ActiveEventNames) {
        Unregister-Event -SourceIdentifier $evName -ErrorAction SilentlyContinue
    }
    if ($script:InstanceMutex -and $script:OwnsMutex) {
        try { $script:InstanceMutex.ReleaseMutex() } catch { }
        try { $script:InstanceMutex.Dispose() } catch { }
    }
}
exit 0
