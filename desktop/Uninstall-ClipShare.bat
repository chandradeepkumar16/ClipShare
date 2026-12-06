@echo off
setlocal
set "APP_DIR=%~dp0"
set "APP_DIR=%APP_DIR:~0,-1%"
set "TEMP_PS=%TEMP%\clipshare_uninstall_%RANDOM%.ps1"

copy /Y "%~dp0uninstall.ps1" "%TEMP_PS%" >nul
if errorlevel 1 (
    echo Failed to stage uninstaller script to %TEMP%.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%TEMP_PS%" -ShowUI -InstallDir "%APP_DIR%" -SelfCleanupScriptPath "%TEMP_PS%"
exit /b %errorlevel%
