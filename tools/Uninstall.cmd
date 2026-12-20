@echo off
chcp 65001 >nul
setlocal
if not exist "%~dp0tools\uninstall.ps1" (
    echo Please extract the whole archive first, then run Uninstall.cmd.
    pause
    exit /b 1
)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\uninstall.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%
