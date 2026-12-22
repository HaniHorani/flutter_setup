@echo off
REM Universal Flutter Installer Launcher
REM Double-click to open the graphical installer (WPF, zero dependencies).
REM Pass any arguments (e.g. Install-Flutter.bat -DryRun -Offline) to run in CLI mode.

if not "%~1"=="" goto :cli

powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0data\engine\gui.ps1"
if errorlevel 1 goto :cli
exit /b 0

:cli
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0data\engine\setup.ps1" %*
if errorlevel 1 (
    echo.
    echo [FAIL] Setup exited with errors. Check the log path printed above.
    pause
)
