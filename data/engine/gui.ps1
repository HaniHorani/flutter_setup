#Requires -Version 5.1
<#
.SYNOPSIS
    Kernel Tech - Modern Zero-Dependency WPF Graphical Installer for Universal Flutter Setup.
    Pure 7-bit ASCII PowerShell script; loads layout from gui.xaml and UTF-8 strings from gui-strings.json.
    Guarantees clean exit (single-instance Mutex + taskkill /T /F + clean PS exit 0).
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
    try {
        $script:InstanceMutex = New-Object System.Threading.Mutex($true, "Local\KernelTech_FlutterInstaller_GUI", [ref]$createdNew)
        $script:OwnsMutex = $createdNew
    } catch {
        $createdNew = $true
    }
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
$brandLogoFrame    = $window.FindName("BrandLogoFrame")
$packageSourceCard = $window.FindName("PackageSourceCard")
$advancedCard      = $window.FindName("AdvancedCard")
$advExpander       = $window.FindName("AdvExpander")
$componentsCard    = $window.FindName("ComponentsCard")
$envInfoText       = $window.FindName("EnvInfoText")
$pathInfoText      = $window.FindName("PathInfoText")
$chkOffline        = $window.FindName("ChkOffline")
$chkUpdates        = $window.FindName("ChkCheckUpdates")
$chkUpdateFlag     = $window.FindName("ChkUpdate")
$chkForceFlag      = $window.FindName("ChkForce")
$txtFlutterRoot    = $window.FindName("TxtFlutterRoot")
$txtSdkRoot        = $window.FindName("TxtSdkRoot")
$btnBrowseFlutter  = $window.FindName("BtnBrowseFlutter")
$btnBrowseSdk      = $window.FindName("BtnBrowseSdk")
$cmbPathScope      = $window.FindName("CmbPathScope")
$cmbMode           = $window.FindName("CmbMode")
$btnPresetAll      = $window.FindName("BtnPresetAll")
$btnPresetNoEmu    = $window.FindName("BtnPresetNoEmu")
$btnPresetLite     = $window.FindName("BtnPresetLite")
$compPanel         = $window.FindName("ComponentsPanel")
$logBox            = $window.FindName("LogBox")
$statusPill        = $window.FindName("StatusPill")
$statusBadge       = $window.FindName("StatusBadge")
$progressLabel     = $window.FindName("ProgressLabel")
$progressPct       = $window.FindName("ProgressPct")
$mainProgress      = $window.FindName("MainProgress")
$btnInstall        = $window.FindName("BtnInstall")
$btnDryRun         = $window.FindName("BtnDryRun")
$btnSelfUpdate     = $window.FindName("BtnSelfUpdate")
$btnCopyCmds       = $window.FindName("BtnCopyCmds")
$btnOpenLogs       = $window.FindName("BtnOpenLogs")
$validationBanner  = $window.FindName("ValidationBanner")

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

function Set-StatusBadgeState {
    param(
        [string]$Text,
        [ValidateSet("Green", "Cyan", "Amber", "Red")]
        [string]$Tone = "Green"
    )
    $statusBadge.Text = $Text
    switch ($Tone) {
        "Green" {
            $statusPill.Background = $brushConverter.ConvertFromString("#064E3B")
            $statusBadge.Foreground = $brushConverter.ConvertFromString("#34D399")
        }
        "Cyan" {
            $statusPill.Background = $brushConverter.ConvertFromString("#0E2A47")
            $statusBadge.Foreground = $brushConverter.ConvertFromString("#22D3EE")
        }
        "Amber" {
            $statusPill.Background = $brushConverter.ConvertFromString("#451A03")
            $statusBadge.Foreground = $brushConverter.ConvertFromString("#FCD34D")
        }
        "Red" {
            $statusPill.Background = $brushConverter.ConvertFromString("#7F1D1D")
            $statusBadge.Foreground = $brushConverter.ConvertFromString("#FCA5A5")
        }
    }
}

function Set-ConfigControlsEnabled {
    param([bool]$Enabled)
    $btnInstall.IsEnabled = $Enabled
    $btnDryRun.IsEnabled = $Enabled
    $btnSelfUpdate.IsEnabled = $Enabled
    if ($packageSourceCard) { $packageSourceCard.IsEnabled = $Enabled }
    if ($advancedCard) { $advancedCard.IsEnabled = $Enabled }
    if ($componentsCard) { $componentsCard.IsEnabled = $Enabled }
}

function Update-TargetPathDisplay {
    $raw = Normalize-DirectoryPath -Path $txtFlutterRoot.Text
    $effectiveRoot = if ([string]::IsNullOrWhiteSpace($raw)) { $paths.FlutterRoot } else { $raw }
    $targetFull = if ($effectiveRoot.EndsWith("\")) { "${effectiveRoot}flutter" } else { "$effectiveRoot\flutter" }
    $pathInfoText.Text = "Target: $targetFull"
    $pathInfoText.ToolTip = $targetFull
}

$txtFlutterRoot.Text = $paths.FlutterRoot
$txtSdkRoot.Text = $paths.AndroidSdkRoot
Update-TargetPathDisplay

# Default to fast Offline mode when local kit is present (RadioButton group enforces single selection)
$chkOffline.IsChecked = $hasLocalFlutter
$chkUpdates.IsChecked = (-not $hasLocalFlutter)

# Populate component rows (CheckBox on left + live-refreshable status pill on right)
$components = @(Get-AllSetupComponents)
$compCheckboxes = @{}
$compPills = @{}
$compPillTexts = @{}

foreach ($comp in $components) {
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
    $pill.Child = $pillText

    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $comp.DisplayName
    $cb.IsChecked = $true
    if ($comp.Required) {
        $cb.IsEnabled = $false
        $cb.ToolTip = $strings.RequiredTooltip
    }

    $row.Children.Add($pill) | Out-Null
    $row.Children.Add($cb) | Out-Null
    $compPanel.Children.Add($row) | Out-Null

    $compCheckboxes[$comp.Name] = $cb
    $compPills[$comp.Name] = $pill
    $compPillTexts[$comp.Name] = $pillText
}

function Update-ComponentStatuses {
    $flNorm = Normalize-DirectoryPath -Path $txtFlutterRoot.Text
    $sdkNorm = Normalize-DirectoryPath -Path $txtSdkRoot.Text
    $flValid = (Test-ValidInstallPath -Path $flNorm).Valid
    $sdkValid = (Test-ValidInstallPath -Path $sdkNorm).Valid
    $inspectPaths = Get-SafeInstallPaths `
        -CustomFlutterRoot $(if ($flValid) { $flNorm } else { "" }) `
        -CustomAndroidSdkRoot $(if ($sdkValid) { $sdkNorm } else { "" })

    $ctxInspect = [PSCustomObject]@{
        ScriptPath = $packagesRoot
        Paths      = $inspectPaths
        Mode       = if ($cmbMode.SelectedIndex -eq 1) { "Official" } else { "Offline" }
    }

    foreach ($comp in $components) {
        try {
            $tRes = & $comp.Test $ctxInspect
            $isHealthy = ($tRes.State -eq "Healthy")
        } catch {
            $isHealthy = $false
            $tRes = [PSCustomObject]@{ State = "Missing"; Detail = "" }
        }
        $pill = $compPills[$comp.Name]
        $pillText = $compPillTexts[$comp.Name]
        $cb = $compCheckboxes[$comp.Name]
        if ($isHealthy) {
            $pill.Background = $brushConverter.ConvertFromString("#064E3B")
            $pillText.Foreground = $brushConverter.ConvertFromString("#34D399")
            $pillText.Text = "Installed"
        } else {
            $pill.Background = $brushConverter.ConvertFromString("#0E2A47")
            $pillText.Foreground = $brushConverter.ConvertFromString("#22D3EE")
            $pillText.Text = "Install"
        }
        if (-not $comp.Required -and $tRes.Detail) {
            $cb.ToolTip = $tRes.Detail
        }
    }
}

Update-ComponentStatuses

# Live synchronization when user types or browses custom paths
$txtFlutterRoot.Add_TextChanged({
    Update-TargetPathDisplay
    if ($validationBanner.Visibility -eq [System.Windows.Visibility]::Visible) {
        $validationBanner.Visibility = [System.Windows.Visibility]::Collapsed
    }
})
$txtSdkRoot.Add_TextChanged({
    if ($validationBanner.Visibility -eq [System.Windows.Visibility]::Visible) {
        $validationBanner.Visibility = [System.Windows.Visibility]::Collapsed
    }
})
$txtFlutterRoot.Add_LostFocus({ Update-ComponentStatuses })
$txtSdkRoot.Add_LostFocus({ Update-ComponentStatuses })

$btnBrowseFlutter.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $strings.BrowseFlutter
    $dlg.SelectedPath = $txtFlutterRoot.Text
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtFlutterRoot.Text = Normalize-DirectoryPath -Path $dlg.SelectedPath
        Update-TargetPathDisplay
        Update-ComponentStatuses
    }
})
$btnBrowseSdk.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = $strings.BrowseSdk
    $dlg.SelectedPath = $txtSdkRoot.Text
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtSdkRoot.Text = Normalize-DirectoryPath -Path $dlg.SelectedPath
        Update-ComponentStatuses
    }
})

# Off-screen screenshot render mode for automated visual QA
if (-not [string]::IsNullOrWhiteSpace($RenderScreenshotPath)) {
    $window.ShowInTaskbar = $false
    $window.WindowStartupLocation = [System.Windows.WindowStartupLocation]::Manual
    $window.Left = -30000
    $window.Top = -30000
    $window.Show()
    $window.UpdateLayout()
    Start-Sleep -Milliseconds 300
    $rootEl = [System.Windows.FrameworkElement]$window.Content
    $w = [Math]::Max(1, [int][Math]::Ceiling($rootEl.ActualWidth))
    $h = [Math]::Max(1, [int][Math]::Ceiling($rootEl.ActualHeight))
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $dv = New-Object System.Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRectangle($window.Background, $null, (New-Object System.Windows.Rect(0, 0, $w, $h)))
    $vb = New-Object System.Windows.Media.VisualBrush($rootEl)
    $dc.DrawRectangle($vb, $null, (New-Object System.Windows.Rect(0, 0, $w, $h)))
    $dc.Close()
    $rtb.Render($dv)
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
        # /T kills the ENTIRE child process tree (cmd.exe, WinRAR.exe, robocopy.exe, flutter.bat, git.exe)
        Start-Process -FilePath "taskkill.exe" -ArgumentList "/PID $ProcessId /T /F" -WindowStyle Hidden -Wait -ErrorAction SilentlyContinue
    } catch { }
}

# Async process runner (handles Setup, DryRun, AND non-blocking SelfUpdate!)
$script:ActiveProcess = $null
$script:ActiveTaskType = "None"  # "Install", "DryRun", "SelfUpdate"
$script:SelfUpdateResultLine = ""
$script:ActiveEventNames = @()
$script:OutputQueue = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(150)

$script:Timer.Add_Tick({
    $line = $null
    $batch = New-Object System.Text.StringBuilder
    while ($script:OutputQueue.TryDequeue([ref]$line)) {
        if ($line -match '^#<\s*CLIXML' -or $line -match '^<Objs Version=') { continue }
        if ($script:ActiveTaskType -eq "SelfUpdate" -and $line.StartsWith("SELFUPDATE_RESULT|")) {
            $script:SelfUpdateResultLine = $line
            continue
        }
        [void]$batch.AppendLine($line)
        if ($script:ActiveTaskType -in @("Install", "DryRun")) {
            if ($line -match 'Stage 1/2') {
                $mainProgress.Value = 15; $progressPct.Text = "15%"; $progressLabel.Text = $strings.Stage1
            } elseif ($line -match 'Installation Plan:') {
                if ($mainProgress.Value -lt 55 -and $script:ActiveTaskType -eq "DryRun") {
                    $mainProgress.Value = 55; $progressPct.Text = "55%"
                }
            } elseif ($line -match 'Stage 2/2') {
                $mainProgress.Value = 35; $progressPct.Text = "35%"; $progressLabel.Text = $strings.Stage2
            } elseif ($line -match '^\[STEP\] Installing ') {
                if ($mainProgress.Value -lt 85) { $mainProgress.Value += 8; $progressPct.Text = "$([int]$mainProgress.Value)%" }
                $progressLabel.Text = $line
            } elseif ($line -match 'Setup Summary') {
                $mainProgress.Value = 92; $progressPct.Text = "92%"; $progressLabel.Text = $strings.Summary
            }
        }
    }
    if ($batch.Length -gt 0) {
        $logBox.AppendText($batch.ToString())
        $logBox.ScrollToEnd()
    }

    if ($script:ActiveProcess -and $script:ActiveProcess.HasExited) {
        # Parameterless WaitForExit guarantees async stdout/stderr EOF callbacks finish before draining!
        try { $script:ActiveProcess.WaitForExit() } catch { }
        $trailing = $null
        $trailBatch = New-Object System.Text.StringBuilder
        while ($script:OutputQueue.TryDequeue([ref]$trailing)) {
            if ($trailing -match '^#<\s*CLIXML' -or $trailing -match '^<Objs Version=') { continue }
            if ($script:ActiveTaskType -eq "SelfUpdate" -and $trailing.StartsWith("SELFUPDATE_RESULT|")) {
                $script:SelfUpdateResultLine = $trailing
                continue
            }
            [void]$trailBatch.AppendLine($trailing)
        }
        if ($trailBatch.Length -gt 0) {
            $logBox.AppendText($trailBatch.ToString())
            $logBox.ScrollToEnd()
        }
        $script:Timer.Stop()
        foreach ($evName in $script:ActiveEventNames) {
            Unregister-Event -SourceIdentifier $evName -ErrorAction SilentlyContinue
        }
        $script:ActiveEventNames = @()
        $code = $script:ActiveProcess.ExitCode
        $taskType = $script:ActiveTaskType
        try { $script:ActiveProcess.Dispose() } catch { }
        $script:ActiveProcess = $null
        $script:ActiveTaskType = "None"
        Set-ConfigControlsEnabled -Enabled $true

        if ($taskType -eq "SelfUpdate") {
            if (-not [string]::IsNullOrWhiteSpace($script:SelfUpdateResultLine)) {
                $parts = $script:SelfUpdateResultLine -split '\|', 4
                $suStatus = if ($parts.Count -gt 1) { $parts[1] } else { "Error" }
                $suMsg = if ($parts.Count -gt 3) { $parts[3] } else { "Update check completed." }
                $logBox.AppendText("[$suStatus] $suMsg`r`n")
                $logBox.ScrollToEnd()
                $progressLabel.Text = $suMsg
                switch ($suStatus) {
                    "Updated"  { Set-StatusBadgeState -Text "Updated" -Tone "Green" }
                    "UpToDate" { Set-StatusBadgeState -Text "Up to Date" -Tone "Green" }
                    "Offline"  { Set-StatusBadgeState -Text "Offline" -Tone "Amber" }
                    "Dirty"    { Set-StatusBadgeState -Text "Local Edits" -Tone "Amber" }
                    "Skipped"  { Set-StatusBadgeState -Text "Skipped" -Tone "Amber" }
                    default    { Set-StatusBadgeState -Text "Update Error" -Tone "Red" }
                }
            } else {
                $progressLabel.Text = "Update check finished (exit code $code)."
                Set-StatusBadgeState -Text "Update Error" -Tone "Red"
            }
            $script:SelfUpdateResultLine = ""
            return
        }

        if ($code -eq 0) {
            $mainProgress.Value = 100
            $progressPct.Text = "100%"
            if ($taskType -eq "DryRun") {
                $progressLabel.Text = $strings.DryRunDoneLabel
                Set-StatusBadgeState -Text $strings.DryRunDoneBadge -Tone "Cyan"
            } else {
                $progressLabel.Text = $strings.DoneLabel
                Set-StatusBadgeState -Text $strings.DoneBadge -Tone "Green"
                Update-ComponentStatuses
            }
        } else {
            $progressLabel.Text = ($strings.ErrLabel -f $code)
            Set-StatusBadgeState -Text $strings.ErrBadge -Tone "Red"
        }
    }
})

function Start-BackgroundPowerShell {
    param(
        [Parameter(Mandatory = $true)][string]$Arguments,
        [Parameter(Mandatory = $true)][string]$TaskType
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = $Arguments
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
    $script:ActiveTaskType = $TaskType

    $proc.Start() | Out-Null
    $proc.BeginOutputReadLine()
    $proc.BeginErrorReadLine()
    $script:ActiveProcess = $proc
    $script:Timer.Start()
}

function Start-SetupRun {
    param([switch]$IsDryRun)
    if ($script:ActiveProcess) { return }

    # Upfront input validation before spawning setup.ps1
    $validationBanner.Visibility = [System.Windows.Visibility]::Collapsed
    $validationBanner.Text = ""
    foreach ($field in @(
        @{ Label = "Flutter Root"; Text = $txtFlutterRoot.Text; Destructive = $false },
        @{ Label = "Android SDK";  Text = $txtSdkRoot.Text;     Destructive = $true }
    )) {
        $vRes = Test-ValidInstallPath -Path $field.Text -DisallowDestructiveRoot:$field.Destructive
        if (-not $vRes.Valid) {
            $msg = "$($field.Label): $($vRes.Error)"
            $validationBanner.Text = $msg
            $validationBanner.Foreground = $brushConverter.ConvertFromString("#FCA5A5")
            $validationBanner.Visibility = [System.Windows.Visibility]::Visible
            if ($advExpander) { $advExpander.IsExpanded = $true }
            $progressLabel.Text = $msg
            Set-StatusBadgeState -Text $strings.InvalidInputBadge -Tone "Red"
            $logBox.Text = "[FAIL] $msg`r`n"
            return
        }
        if ($vRes.Warning) {
            $validationBanner.Text = "$($field.Label) warning: $($vRes.Warning)"
            $validationBanner.Foreground = $brushConverter.ConvertFromString("#FCD34D")
            $validationBanner.Visibility = [System.Windows.Visibility]::Visible
            if ($advExpander) { $advExpander.IsExpanded = $true }
        }
    }

    # Check FlutterRoot vs AndroidSdkRoot overlap (prevents AndroidSdk -ReplaceTarget from wiping Flutter!)
    $effPaths = Get-SafeInstallPaths `
        -CustomFlutterRoot (Normalize-DirectoryPath -Path $txtFlutterRoot.Text) `
        -CustomAndroidSdkRoot (Normalize-DirectoryPath -Path $txtSdkRoot.Text)
    $comboCheck = Test-InstallPathsSafeCombination -FlutterRoot $effPaths.FlutterRoot -AndroidSdkRoot $effPaths.AndroidSdkRoot
    if (-not $comboCheck.Valid) {
        $validationBanner.Text = $comboCheck.Error
        $validationBanner.Foreground = $brushConverter.ConvertFromString("#FCA5A5")
        $validationBanner.Visibility = [System.Windows.Visibility]::Visible
        if ($advExpander) { $advExpander.IsExpanded = $true }
        $progressLabel.Text = $comboCheck.Error
        Set-StatusBadgeState -Text $strings.InvalidInputBadge -Tone "Red"
        $logBox.Text = "[FAIL] $($comboCheck.Error)`r`n"
        return
    }

    $logBox.Clear()
    $mainProgress.Value = 5
    $progressPct.Text = "5%"
    $progressLabel.Text = if ($IsDryRun) { $strings.StartingDryRun } else { $strings.StartingInstall }
    Set-StatusBadgeState -Text $(if ($IsDryRun) { $strings.DryRunBadge } else { $strings.InstallingBadge }) -Tone "Cyan"
    Set-ConfigControlsEnabled -Enabled $false

    $setupScript = Join-Path $engineRoot "setup.ps1"
    $argList = New-Object System.Collections.Generic.List[string]
    $argList.Add("-NoProfile")
    $argList.Add("-ExecutionPolicy")
    $argList.Add("Bypass")
    $argList.Add("-File")
    $argList.Add((Format-QuotedArgument $setupScript))
    $argList.Add("-NonInteractive")

    if ($chkOffline.IsChecked) { $argList.Add("-Offline") }
    if ($chkUpdateFlag.IsChecked) { $argList.Add("-Update") }
    if ($chkForceFlag.IsChecked) { $argList.Add("-Force") }
    if ($IsDryRun) { $argList.Add("-DryRun") }

    $scopeVal = if ($cmbPathScope.SelectedIndex -eq 1) { "Machine" } else { "User" }
    $modeVal = if ($cmbMode.SelectedIndex -eq 1) { "Official" } else { "Offline" }
    $argList.Add("-PathScope"); $argList.Add($scopeVal)
    $argList.Add("-Mode"); $argList.Add($modeVal)

    $flRootClean = Normalize-DirectoryPath -Path $txtFlutterRoot.Text
    if (-not [string]::IsNullOrWhiteSpace($flRootClean)) {
        $argList.Add("-FlutterRoot"); $argList.Add((Format-QuotedArgument $flRootClean))
    }
    $sdkRootClean = Normalize-DirectoryPath -Path $txtSdkRoot.Text
    if (-not [string]::IsNullOrWhiteSpace($sdkRootClean)) {
        $argList.Add("-AndroidSdkRoot"); $argList.Add((Format-QuotedArgument $sdkRootClean))
    }

    $skipped = @()
    foreach ($kv in $compCheckboxes.GetEnumerator()) {
        if (-not $kv.Value.IsChecked) { $skipped += $kv.Key }
    }
    if ($skipped.Count -gt 0) {
        $argList.Add("-Skip")
        $argList.Add(($skipped -join ","))
    }

    $taskKind = if ($IsDryRun) { "DryRun" } else { "Install" }
    Start-BackgroundPowerShell -Arguments ($argList -join " ") -TaskType $taskKind
}

$btnInstall.Add_Click({ Start-SetupRun })
$btnDryRun.Add_Click({ Start-SetupRun -IsDryRun })

$btnSelfUpdate.Add_Click({
    if ($script:ActiveProcess) { return }
    $script:SelfUpdateResultLine = ""
    Set-StatusBadgeState -Text $strings.UpdatingBadge -Tone "Cyan"
    Set-ConfigControlsEnabled -Enabled $false
    $progressLabel.Text = "Checking for Kernel Tech Installer updates (origin/main)..."
    $logBox.AppendText("[STEP] Checking for Kernel Tech Installer updates (git pull --ff-only origin main)...`r`n")
    $logBox.ScrollToEnd()

    # Run git fetch/pull asynchronously in a background child process so WPF UI thread NEVER freezes!
    $escapedEngine = $engineRoot.Replace("'", "''")
    $escapedRepo = $repoRoot.Replace("'", "''")
    $cmdScript = "& { `$ProgressPreference = 'SilentlyContinue'; . '$escapedEngine\lib\Common.ps1'; . '$escapedEngine\components\Git.ps1'; . '$escapedEngine\lib\SelfUpdate.ps1'; `$r = Invoke-InstallerSelfUpdate -RepoRoot '$escapedRepo' -Branch 'main' -TimeoutSeconds 8; Write-Output ('SELFUPDATE_RESULT|' + `$r.Status + '|' + `$r.Updated + '|' + `$r.Message) }"
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($cmdScript))
    Start-BackgroundPowerShell -Arguments "-NoProfile -InputFormat None -OutputFormat Text -ExecutionPolicy Bypass -EncodedCommand $encoded" -TaskType "SelfUpdate"
})

$btnCopyCmds.Add_Click({
    $cmds = "flutter create --offline my_app`r`ncd my_app`r`nflutter build apk --debug --no-pub"
    try {
        [System.Windows.Clipboard]::SetText($cmds)
        $progressLabel.Text = $strings.CopiedLabel
    } catch {
        $progressLabel.Text = $strings.ClipboardError
    }
})

$btnOpenLogs.Add_Click({
    try {
        $logDir = Join-Path $env:LOCALAPPDATA "FlutterSetup\logs"
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        Start-Process -FilePath "explorer.exe" -ArgumentList $logDir
    } catch {
        $progressLabel.Text = "Could not open logs folder: $($_.Exception.Message)"
    }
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
        try { $script:ActiveProcess.Dispose() } catch { }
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
    if ($script:ActiveProcess) {
        try { $script:ActiveProcess.Dispose() } catch { }
        $script:ActiveProcess = $null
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