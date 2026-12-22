@echo off
REM Synchronize and update the offline packages inside data\packages\
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0data\engine\build-kit.ps1" %*
echo.
pause
