#Requires -Version 5.1
<#
.SYNOPSIS
    Modern Zero-Dependency WPF Graphical Installer for Universal Flutter Setup.
    Uses built-in Windows .NET PresentationFramework (no extra downloads required).
    Includes presets (Full / No Emulator / Lightweight VS Code), Force Replace / Update,
    component checkboxes, and collapsible Advanced Options (paths, PathScope, Mode).
#>
[CmdletBinding()]
param(
    [switch]$VerifyOnly
)

$ErrorActionPreference = "Stop"
$engineRoot = $PSScriptRoot

# Load WPF & Forms (for FolderBrowserDialog) — built-in to Windows 10/11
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

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Universal Flutter Installer"
        Height="740" Width="880" MinHeight="660" MinWidth="780"
        WindowStartupLocation="CenterScreen"
        Background="#0F172A" Foreground="#F8FAFC" FontFamily="Segoe UI">
    <Window.Resources>
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#F1F5F9"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Margin" Value="0,3,0,3"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
        </Style>
        <Style TargetType="Button" x:Key="PrimaryBtn">
            <Setter Property="Background" Value="#0284C7"/>
            <Setter Property="Foreground" Value="White"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="Padding" Value="20,10"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
        <Style TargetType="Button" x:Key="SecondaryBtn">
            <Setter Property="Background" Value="#334155"/>
            <Setter Property="Foreground" Value="#F8FAFC"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="Padding" Value="11,6"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
        <Style TargetType="Button" x:Key="PresetBtn">
            <Setter Property="Background" Value="#0F172A"/>
            <Setter Property="Foreground" Value="#38BDF8"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="Padding" Value="8,4"/>
            <Setter Property="Margin" Value="0,0,5,6"/>
            <Setter Property="BorderBrush" Value="#334155"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
    </Window.Resources>

    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header -->
        <Border Grid.Row="0" Background="#1E293B" CornerRadius="10" Padding="18,12" Margin="0,0,0,10">
            <DockPanel>
                <StackPanel DockPanel.Dock="Left">
                    <TextBlock Text="Universal Flutter Installer" FontSize="21" FontWeight="Bold" Foreground="#38BDF8"/>
                    <TextBlock Text="بيئة Flutter كاملة جاهزة للعمل بدون إنترنت أو VPN" FontSize="12.5" Foreground="#94A3B8" Margin="0,2,0,0"/>
                </StackPanel>
                <StackPanel DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Center">
                    <TextBlock x:Name="EnvInfoText" FontSize="11.5" Foreground="#CBD5E1" TextAlignment="Right"/>
                    <TextBlock x:Name="PathInfoText" FontSize="11" Foreground="#64748B" TextAlignment="Right" Margin="0,2,0,0"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <!-- Mode & Update Options Card -->
        <Border Grid.Row="1" Background="#1E293B" CornerRadius="10" Padding="14,10" Margin="0,0,0,10">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="16"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <StackPanel Grid.Column="0">
                    <TextBlock Text="مصدر التثبيت" FontSize="12" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,4"/>
                    <CheckBox x:Name="ChkOffline" Content="تثبيت محلي سريع (Offline — بدون إنترنت أو VPN)" FontWeight="SemiBold"/>
                    <CheckBox x:Name="ChkCheckUpdates" Content="فحص التحديثات عبر الإنترنت (يتطلب إنترنت / VPN)"/>
                </StackPanel>

                <StackPanel Grid.Column="2">
                    <TextBlock Text="التعامل مع النسخ الموجودة مسبقاً" FontSize="12" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,4"/>
                    <CheckBox x:Name="ChkUpdate" Content="تحديث الإصدارات الأقدم تلقائياً (-Update)"/>
                    <CheckBox x:Name="ChkForce" Content="استبدال / إعادة تثبيت النسخ الموجودة (-Force)" ToolTip="يستبدل Flutter والأدوات المحددة بأمان مع نسخة احتياطية تلقائية"/>
                </StackPanel>
            </Grid>
        </Border>

        <!-- Collapsible Advanced Options (clean for beginners, powerful for pros) -->
        <Border Grid.Row="2" Background="#1E293B" CornerRadius="8" Padding="12,6" Margin="0,0,0,10">
            <Expander Header="خيارات متقدمة للمحترفين (المسارات، نطاق PATH، وضع SDK)" Foreground="#94A3B8" FontSize="12" IsExpanded="False">
                <Grid Margin="0,8,0,4">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="125"/>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="Auto"/>
                    </Grid.ColumnDefinitions>

                    <TextBlock Grid.Row="0" Grid.Column="0" Text="مسار Flutter:" Foreground="#CBD5E1" VerticalAlignment="Center"/>
                    <TextBox x:Name="TxtFlutterRoot" Grid.Row="0" Grid.Column="1" Background="#0B1220" Foreground="#F8FAFC" BorderBrush="#334155" Padding="6,4" Margin="0,0,6,6"/>
                    <Button x:Name="BtnBrowseFlutter" Grid.Row="0" Grid.Column="2" Content="تصفح..." Style="{StaticResource SecondaryBtn}" Margin="0,0,0,6"/>

                    <TextBlock Grid.Row="1" Grid.Column="0" Text="مسار Android SDK:" Foreground="#CBD5E1" VerticalAlignment="Center"/>
                    <TextBox x:Name="TxtSdkRoot" Grid.Row="1" Grid.Column="1" Background="#0B1220" Foreground="#F8FAFC" BorderBrush="#334155" Padding="6,4" Margin="0,0,6,6"/>
                    <Button x:Name="BtnBrowseSdk" Grid.Row="1" Grid.Column="2" Content="تصفح..." Style="{StaticResource SecondaryBtn}" Margin="0,0,0,6"/>

                    <StackPanel Grid.Row="2" Grid.Column="0" Grid.ColumnSpan="3" Orientation="Horizontal" Margin="0,2,0,0">
                        <TextBlock Text="نطاق PATH:" Foreground="#CBD5E1" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <ComboBox x:Name="CmbPathScope" Width="170" Margin="0,0,20,0" SelectedIndex="0">
                            <ComboBoxItem Content="User (المستخدم الحالي)"/>
                            <ComboBoxItem Content="Machine (النظام بالكامل)"/>
                        </ComboBox>
                        <TextBlock Text="وضع SDK:" Foreground="#CBD5E1" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <ComboBox x:Name="CmbMode" Width="210" SelectedIndex="0">
                            <ComboBoxItem Content="Offline (فك SDK و Gradle محلياً)"/>
                            <ComboBoxItem Content="Official (إدارة SDK عبر Studio)"/>
                        </ComboBox>
                    </StackPanel>
                </Grid>
            </Expander>
        </Border>

        <!-- Main Body: Components List + Live Log -->
        <Grid Grid.Row="3" Margin="0,0,0,10">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="335"/>
                <ColumnDefinition Width="12"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- Components Card with Quick Presets -->
            <Border Grid.Column="0" Background="#1E293B" CornerRadius="10" Padding="14">
                <DockPanel>
                    <StackPanel DockPanel.Dock="Top">
                        <TextBlock Text="اختر المكوّنات (Components)" FontSize="13.5" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,6"/>
                        <WrapPanel Margin="0,0,0,4">
                            <Button x:Name="BtnPresetAll" Content="الكل (كامل)" Style="{StaticResource PresetBtn}"/>
                            <Button x:Name="BtnPresetNoEmu" Content="بدون محاكي" Style="{StaticResource PresetBtn}"/>
                            <Button x:Name="BtnPresetLite" Content="خفيف (VS Code)" Style="{StaticResource PresetBtn}"/>
                        </WrapPanel>
                    </StackPanel>
                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                        <StackPanel x:Name="ComponentsPanel"/>
                    </ScrollViewer>
                </DockPanel>
            </Border>

            <!-- Live Log Card -->
            <Border Grid.Column="2" Background="#1E293B" CornerRadius="10" Padding="14">
                <DockPanel>
                    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,6">
                        <TextBlock Text="سجل التثبيت المباشر (Live Log)" FontSize="13.5" FontWeight="SemiBold" Foreground="#38BDF8"/>
                        <TextBlock x:Name="StatusBadge" Text="جاهز للبدء" HorizontalAlignment="Right" FontSize="12" FontWeight="SemiBold" Foreground="#22C55E"/>
                    </DockPanel>
                    <TextBox x:Name="LogBox" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                             Background="#0B1220" Foreground="#E2E8F0" BorderThickness="0" Padding="10"
                             FontFamily="Consolas" FontSize="11.5" AcceptsReturn="True"/>
                </DockPanel>
            </Border>
        </Grid>

        <!-- Progress Bar -->
        <Border Grid.Row="4" Background="#1E293B" CornerRadius="8" Padding="12,8" Margin="0,0,0,10">
            <StackPanel>
                <DockPanel Margin="0,0,0,5">
                    <TextBlock x:Name="ProgressLabel" Text="بانتظار الضغط على ابدأ التثبيت... (تحذير Network resources في flutter doctor طبيعي بدون VPN)" FontSize="11.5" Foreground="#CBD5E1"/>
                    <TextBlock x:Name="ProgressPct" Text="0%" HorizontalAlignment="Right" FontSize="12" FontWeight="Bold" Foreground="#38BDF8"/>
                </DockPanel>
                <ProgressBar x:Name="MainProgress" Height="9" Minimum="0" Maximum="100" Value="0" Background="#334155" Foreground="#38BDF8" BorderThickness="0"/>
            </StackPanel>
        </Border>

        <!-- Footer Buttons -->
        <DockPanel Grid.Row="5">
            <StackPanel DockPanel.Dock="Left" Orientation="Horizontal">
                <Button x:Name="BtnCopyCmds" Content="نسخ أوامر Offline" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0"/>
                <Button x:Name="BtnOpenLogs" Content="فتح السجلات" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0"/>
                <Button x:Name="BtnDryRun" Content="معاينة الخطة (DryRun)" Style="{StaticResource SecondaryBtn}"/>
            </StackPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" HorizontalAlignment="Right">
                <Button x:Name="BtnInstall" Content="ابدأ التثبيت الآن" Style="{StaticResource PrimaryBtn}"/>
            </StackPanel>
        </DockPanel>
    </Grid>
</Window>
"@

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

$envInfoText.Text = "Elevation: $elevationType | Packages: $(if ($hasLocalFlutter) { 'Local Kit Ready' } else { 'Online Needed' })"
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
    $dlg.Description = "اختر المجلد الأب لتثبيت Flutter"
    $dlg.SelectedPath = $txtFlutterRoot.Text
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtFlutterRoot.Text = $dlg.SelectedPath
        $pathInfoText.Text = "Flutter: $($dlg.SelectedPath)\flutter"
    }
})
$btnBrowseSdk.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "اختر مسار Android SDK"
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
        $cb.ToolTip = "مكوّن أساسي إلزامي"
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
        if ($line -match 'Stage 1/2') { $mainProgress.Value = 15; $progressPct.Text = "15%"; $progressLabel.Text = "المرحلة 1/2: فحص الجهاز وتجهيز الخطة..." }
        elseif ($line -match 'Stage 2/2') { $mainProgress.Value = 35; $progressPct.Text = "35%"; $progressLabel.Text = "المرحلة 2/2: جاري التثبيت..." }
        elseif ($line -match 'Installing ') {
            if ($mainProgress.Value -lt 85) { $mainProgress.Value += 8; $progressPct.Text = "$([int]$mainProgress.Value)%" }
            $progressLabel.Text = $line
        }
        elseif ($line -match 'Setup Summary') { $mainProgress.Value = 92; $progressPct.Text = "92%"; $progressLabel.Text = "التحقق النهائي وتشغيل flutter doctor..." }
    }

    if ($script:ActiveProcess -and $script:ActiveProcess.HasExited) {
        # Drain any trailing output before stopping timer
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
            $progressLabel.Text = "اكتمل بنجاح! افتح نافذة Terminal جديدة وجرّب: flutter create --offline my_app"
            $statusBadge.Text = "مكتمل بنجاح"
            $statusBadge.Foreground = [System.Windows.Media.Brushes]::LightGreen
        } else {
            $progressLabel.Text = "انتهى مع أخطاء (كود $code) — راجع السجل أعلاه."
            $statusBadge.Text = "توجد أخطاء"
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
    $statusBadge.Text = if ($IsDryRun) { "معاينة..." } else { "جاري التثبيت..." }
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
    $progressLabel.Text = "تم نسخ أوامر إنشاء وبناء أول تطبيق بدون إنترنت إلى الحافظة!"
})

$btnOpenLogs.Add_Click({
    $logDir = Join-Path $env:LOCALAPPDATA "FlutterSetup\logs"
    if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    Start-Process -FilePath "explorer.exe" -ArgumentList $logDir
})

$window.ShowDialog() | Out-Null
