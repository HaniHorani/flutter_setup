#Requires -Version 5.1
<#
.SYNOPSIS
    Modern Zero-Dependency WPF Graphical Installer for Universal Flutter Setup.
    Uses built-in Windows .NET PresentationFramework (no extra downloads required).
#>
[CmdletBinding()]
param(
    [switch]$VerifyOnly
)

$ErrorActionPreference = "Stop"
$engineRoot = $PSScriptRoot

# Load WPF assemblies (built-in to Windows 10/11)
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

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
        Height="680" Width="820" MinHeight="620" MinWidth="740"
        WindowStartupLocation="CenterScreen"
        Background="#0F172A" Foreground="#F8FAFC" FontFamily="Segoe UI">
    <Window.Resources>
        <Style TargetType="CheckBox">
            <Setter Property="Foreground" Value="#F1F5F9"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="Margin" Value="0,4,0,4"/>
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
            <Setter Property="Padding" Value="12,7"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
    </Window.Resources>

    <Grid Margin="20">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Header -->
        <Border Grid.Row="0" Background="#1E293B" CornerRadius="10" Padding="18,14" Margin="0,0,0,12">
            <DockPanel>
                <StackPanel DockPanel.Dock="Left">
                    <TextBlock Text="Universal Flutter Installer" FontSize="22" FontWeight="Bold" Foreground="#38BDF8"/>
                    <TextBlock x:Name="SubtitleText" Text="بيئة Flutter كاملة جاهزة للعمل بدون إنترنت أو VPN" FontSize="13" Foreground="#94A3B8" Margin="0,3,0,0"/>
                </StackPanel>
                <StackPanel DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Center">
                    <TextBlock x:Name="EnvInfoText" FontSize="11.5" Foreground="#CBD5E1" TextAlignment="Right"/>
                    <TextBlock x:Name="PathInfoText" FontSize="11" Foreground="#64748B" TextAlignment="Right" Margin="0,2,0,0"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <!-- Mode & Options Card -->
        <Border Grid.Row="1" Background="#1E293B" CornerRadius="10" Padding="16,12" Margin="0,0,0,12">
            <StackPanel>
                <CheckBox x:Name="ChkOffline" Content="التثبيت المحلي السريع (Offline) — بدون إنترنت أو VPN (موصى به)" FontWeight="SemiBold"/>
                <CheckBox x:Name="ChkCheckUpdates" Content="فحص التحديثات من الإنترنت (يتطلب إنترنت جيد / VPN للوصول لخوادم Google)"/>
                <TextBlock x:Name="VpnHintText" Text="ملاحظة: إذا ظهر تحذير Network resources في flutter doctor بدون VPN فهو طبيعي ولا يؤثر على بناء APK محلياً."
                           FontSize="11.5" Foreground="#94A3B8" Margin="22,2,0,0" TextWrapping="Wrap"/>
            </StackPanel>
        </Border>

        <!-- Main Body: Components List + Live Log -->
        <Grid Grid.Row="2" Margin="0,0,0,12">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="320"/>
                <ColumnDefinition Width="12"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- Components Card -->
            <Border Grid.Column="0" Background="#1E293B" CornerRadius="10" Padding="14">
                <DockPanel>
                    <TextBlock DockPanel.Dock="Top" Text="المكوّنات (Components)" FontSize="14" FontWeight="SemiBold" Foreground="#38BDF8" Margin="0,0,0,8"/>
                    <ScrollViewer VerticalScrollBarVisibility="Auto">
                        <StackPanel x:Name="ComponentsPanel"/>
                    </ScrollViewer>
                </DockPanel>
            </Border>

            <!-- Live Log Card -->
            <Border Grid.Column="2" Background="#1E293B" CornerRadius="10" Padding="14">
                <DockPanel>
                    <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
                        <TextBlock Text="سجل التثبيت المباشر (Live Log)" FontSize="14" FontWeight="SemiBold" Foreground="#38BDF8"/>
                        <TextBlock x:Name="StatusBadge" Text="جاهز للبدء" HorizontalAlignment="Right" FontSize="12" FontWeight="SemiBold" Foreground="#22C55E"/>
                    </DockPanel>
                    <TextBox x:Name="LogBox" IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto"
                             Background="#0B1220" Foreground="#E2E8F0" BorderThickness="0" Padding="10"
                             FontFamily="Consolas" FontSize="11.5" AcceptsReturn="True"/>
                </DockPanel>
            </Border>
        </Grid>

        <!-- Progress Bar -->
        <Border Grid.Row="3" Background="#1E293B" CornerRadius="8" Padding="12,10" Margin="0,0,0,12">
            <StackPanel>
                <DockPanel Margin="0,0,0,6">
                    <TextBlock x:Name="ProgressLabel" Text="بانتظار الضغط على ابدأ التثبيت..." FontSize="12" Foreground="#CBD5E1"/>
                    <TextBlock x:Name="ProgressPct" Text="0%" HorizontalAlignment="Right" FontSize="12" FontWeight="Bold" Foreground="#38BDF8"/>
                </DockPanel>
                <ProgressBar x:Name="MainProgress" Height="10" Minimum="0" Maximum="100" Value="0" Background="#334155" Foreground="#38BDF8" BorderThickness="0"/>
            </StackPanel>
        </Border>

        <!-- Footer Buttons & Offline Quick Commands -->
        <DockPanel Grid.Row="4">
            <StackPanel DockPanel.Dock="Left" Orientation="Horizontal">
                <Button x:Name="BtnCopyCmds" Content="نسخ أوامر Offline" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0"/>
                <Button x:Name="BtnOpenLogs" Content="فتح مجلد السجلات" Style="{StaticResource SecondaryBtn}" Margin="0,0,8,0"/>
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
$envInfoText   = $window.FindName("EnvInfoText")
$pathInfoText  = $window.FindName("PathInfoText")
$chkOffline    = $window.FindName("ChkOffline")
$chkUpdates    = $window.FindName("ChkCheckUpdates")
$compPanel     = $window.FindName("ComponentsPanel")
$logBox        = $window.FindName("LogBox")
$statusBadge   = $window.FindName("StatusBadge")
$progressLabel = $window.FindName("ProgressLabel")
$progressPct   = $window.FindName("ProgressPct")
$mainProgress  = $window.FindName("MainProgress")
$btnInstall    = $window.FindName("BtnInstall")
$btnDryRun     = $window.FindName("BtnDryRun")
$btnCopyCmds   = $window.FindName("BtnCopyCmds")
$btnOpenLogs   = $window.FindName("BtnOpenLogs")

$envInfoText.Text = "Elevation: $elevationType | Packages: $(if ($hasLocalFlutter) { 'Local Kit Ready' } else { 'Online Needed' })"
$pathInfoText.Text = "Flutter: $($paths.FlutterRoot)\flutter"

# Default to fast Offline mode when local kit is present
$chkOffline.IsChecked = $hasLocalFlutter
$chkUpdates.IsChecked = (-not $hasLocalFlutter)

$chkOffline.Add_Checked({ $chkUpdates.IsChecked = $false })
$chkUpdates.Add_Checked({ $chkOffline.IsChecked = $false })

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

# Helper to launch setup.ps1 asynchronously and stream output to LogBox
$script:ActiveProcess = $null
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
        $script:Timer.Stop()
        $code = $script:ActiveProcess.ExitCode
        $script:ActiveProcess = $null
        $btnInstall.IsEnabled = $true
        $btnDryRun.IsEnabled = $true

        if ($code -eq 0) {
            $mainProgress.Value = 100
            $progressPct.Text = "100%"
            $progressLabel.Text = "اكتمل التثبيت بنجاح! افتح نافذة Terminal جديدة وجرّب: flutter create --offline my_app"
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
    $args = New-Object System.Collections.Generic.List[string]
    $args.Add("-NoProfile")
    $args.Add("-ExecutionPolicy")
    $args.Add("Bypass")
    $args.Add("-File")
    $args.Add("`"$setupScript`"")
    $args.Add("-NonInteractive")
    if ($chkOffline.IsChecked) { $args.Add("-Offline") }
    if ($IsDryRun) { $args.Add("-DryRun") }

    $skipped = @()
    foreach ($kv in $compCheckboxes.GetEnumerator()) {
        if (-not $kv.Value.IsChecked) { $skipped += $kv.Key }
    }
    if ($skipped.Count -gt 0) {
        $args.Add("-Skip")
        $args.Add(($skipped -join ","))
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = ($args -join " ")
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $proc.EnableRaisingEvents = $true

    $q = $script:OutputQueue
    $handler = {
        param($s, $e)
        if ($null -ne $e.Data) { $q.Enqueue($e.Data) }
    }
    Register-ObjectEvent -InputObject $proc -EventName OutputDataReceived -Action $handler | Out-Null
    Register-ObjectEvent -InputObject $proc -EventName ErrorDataReceived -Action $handler | Out-Null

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
