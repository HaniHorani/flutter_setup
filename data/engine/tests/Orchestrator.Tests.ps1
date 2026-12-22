#Requires -Version 5.1

$repoRoot = Split-Path -Parent $PSScriptRoot
$setupScript = Join-Path $repoRoot "setup.ps1"
$guiScript = Join-Path $repoRoot "gui.ps1"

Describe "setup.ps1 Orchestrator & WPF GUI" {
    Context "DryRun on host machine" {
        It "completes cleanly with exit code 0 and makes no changes in DryRun + Offline + NonInteractive mode" {
            $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive 2>&1
            $LASTEXITCODE | Should Be 0
            $joined = ($out | Out-String)
            $joined | Should Match 'DRY-RUN'
            $joined | Should Match 'Git'
            $joined | Should Match 'Flutter'
            $joined | Should Not Match 'u\{'
        }
    }

    Context "Skip parameter" {
        It "honors -Skip for optional components in DryRun" {
            $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive -Skip "Emulator,VSCode" 2>&1
            $LASTEXITCODE | Should Be 0
            $joined = ($out | Out-String)
            $joined | Should Match 'Emulator.*Skip'
            $joined | Should Match 'VSCode.*Skip'
        }
    }

    Context "Clean-PC DryRun simulation (empty custom Flutter & SDK roots)" {
        It "plans Install for Flutter, AndroidSdk, and Licenses from local data/packages" {
            $emptyFl = Join-Path $TestDrive "clean_fl"
            $emptySdk = Join-Path $TestDrive "clean_sdk"
            $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive -FlutterRoot $emptyFl -AndroidSdkRoot $emptySdk 2>&1
            $LASTEXITCODE | Should Be 0
            $joined = ($out | Out-String)
            $joined | Should Match 'Flutter\s*\|\s*Install\s*\|\s*Local \(flutter_windows_'
            $joined | Should Match 'AndroidSdk\s*\|\s*Install\s*\|\s*Local \(Android\.rar\)'
            $joined | Should Match 'Licenses\s*\|\s*Install\s*\|\s*Action'
        }

        It "accepts drive root path C:\ cleanly and rejects nonexistent drive Z:\ upfront" {
            $outOk = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive -FlutterRoot "C:\" 2>&1
            $LASTEXITCODE | Should Be 0

            $outBad = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive -FlutterRoot "Z:\nonexist_drive_qa" 2>&1
            $LASTEXITCODE | Should Be 1
            ($outBad | Out-String) | Should Match 'does not exist'
        }

        It "switches SourceType to Download when -Update chooses a newer online release" {
            $txt = [System.IO.File]::ReadAllText($setupScript)
            $txt | Should Match '(?s)if \(\$Update\) \{[^}]*SourceType\s*=\s*"Download"'
        }

        It "blocks overlapping FlutterRoot and AndroidSdkRoot and destructive SDK roots upfront" {
            $outOverlap = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive -FlutterRoot "C:\src" -AndroidSdkRoot "C:\src" 2>&1
            $LASTEXITCODE | Should Be 1
            ($outOverlap | Out-String) | Should Match 'cannot be the same or nested'

            $outRootSdk = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setupScript -DryRun -Offline -NonInteractive -AndroidSdkRoot "C:\" 2>&1
            $LASTEXITCODE | Should Be 1
            ($outRootSdk | Out-String) | Should Match 'dedicated subfolder'
        }
    }

    Context "WPF Graphical Installer (gui.ps1)" {
        It "loads and validates WPF XAML cleanly with zero external dependencies" {
            $out = & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $guiScript -VerifyOnly 2>&1
            $LASTEXITCODE | Should Be 0
            ($out | Out-String) | Should Match 'WPF_XAML_VALID'
        }

        It "exits completely with zero leftover background processes when window is closed" {
            $p = Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile", "-STA", "-WindowStyle", "Hidden", "-ExecutionPolicy", "Bypass", "-File", $guiScript) -PassThru
            try {
                $dl = [DateTime]::UtcNow.AddSeconds(12)
                while ($p.MainWindowHandle -eq [IntPtr]::Zero -and -not $p.HasExited -and [DateTime]::UtcNow -lt $dl) {
                    Start-Sleep -Milliseconds 150
                    $p.Refresh()
                }
                $p.MainWindowHandle | Should Not Be ([IntPtr]::Zero)
                $p.CloseMainWindow() | Out-Null
                $exited = $p.WaitForExit(5000)
                $exited | Should Be $true
                $p.ExitCode | Should Be 0
            } finally {
                if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
            }
        }

        It "launches via Install-Flutter.bat, opens visible Kernel Tech window, and exits cleanly on close" {
            $batPath = Join-Path (Split-Path -Parent (Split-Path -Parent $repoRoot)) "Install-Flutter.bat"
            $beforePids = @(Get-Process powershell -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Id)
            # Launch detached (do NOT pipe stdout, otherwise PS waits for inherited handle until GUI closes!)
            Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"`"$batPath`"`"" -WindowStyle Hidden | Out-Null
            $launched = $null
            $dl = [DateTime]::UtcNow.AddSeconds(12)
            while (-not $launched -and [DateTime]::UtcNow -lt $dl) {
                Start-Sleep -Milliseconds 200
                $cands = @(Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { $beforePids -notcontains $_.Id -and $_.MainWindowHandle -ne [IntPtr]::Zero })
                if ($cands.Count -gt 0) { $launched = $cands[0] }
            }
            $launched | Should Not BeNullOrEmpty
            try {
                $launched.MainWindowTitle | Should Match 'Kernel Tech'
                $launched.CloseMainWindow() | Out-Null
                $launched.WaitForExit(5000) | Should Be $true
            } finally {
                if ($launched -and -not $launched.HasExited) { Stop-Process -Id $launched.Id -Force -ErrorAction SilentlyContinue }
            }
        }
    }

    Context "PowerShell 5.1 Syntax & Encoding Guard (all scripts)" {
        It "parses every .ps1 file in data/engine with zero syntax errors in PS 5.1" {
            $allPs1 = @(Get-ChildItem -Path $repoRoot -Recurse -Filter "*.ps1")
            $allPs1.Count | Should BeGreaterThan 15
            foreach ($f in $allPs1) {
                $tokens = $null
                $errs = $null
                [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs) | Out-Null
                $errs.Count | Should Be 0
            }
        }

        It "contains zero invalid PS 5.1 '(if (' expression anti-patterns across all runtime scripts" {
            $runtimeScripts = @(Get-ChildItem -Path $repoRoot -Recurse -Filter "*.ps1" | Where-Object { $_.FullName -notmatch '\\tests\\' })
            $hits = @()
            foreach ($f in $runtimeScripts) {
                $matches = Select-String -Path $f.FullName -Pattern '(?<!\$)\(\s*if\s*\('
                if ($matches) { $hits += $matches }
            }
            $hits.Count | Should Be 0
        }

        It "contains zero non-ASCII bytes in any .ps1 file (prevents PS 5.1 ANSI/codepage parse crashes)" {
            $allPs1 = @(Get-ChildItem -Path $repoRoot -Recurse -Filter "*.ps1")
            $badFiles = @()
            foreach ($f in $allPs1) {
                $nonAscii = @([System.IO.File]::ReadAllBytes($f.FullName) | Where-Object { $_ -gt 127 })
                if ($nonAscii.Count -gt 0) { $badFiles += $f.Name }
            }
            $badFiles.Count | Should Be 0
        }
    }
}
