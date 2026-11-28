@echo off
cd /d "%~dp0"
echo Building ClipShare.exe...
call npx pkg server.js --targets node18-win-x64 --output ClipShare.exe
if errorlevel 1 exit /b 1

where makensis >nul 2>nul
if errorlevel 1 (
    echo makensis not found in PATH. Install NSIS to build ClipShare-Setup-1.0.0.exe.
    exit /b 0
)

echo Building NSIS installer...
makensis installer\clipshare.nsi
