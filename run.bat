@echo off
REM Launch Universal Flutter Installer (runs as standard user; handles UAC smartly inside setup.ps1)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup.ps1" %*
if errorlevel 1 (
    echo.
    echo [FAIL] Setup exited with errors. Check the log path printed above.
    pause
)
