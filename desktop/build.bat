@echo off
setlocal
cd /d "%~dp0"
set "npm_config_cache=E:\Tools\npm-cache"
set "PKG_CACHE_PATH=E:\Tools\pkg-cache"
set "TEMP=E:\Tools\Temp"
set "TMP=E:\Tools\Temp"
if not exist "%npm_config_cache%" mkdir "%npm_config_cache%"
if not exist "%PKG_CACHE_PATH%" mkdir "%PKG_CACHE_PATH%"
if not exist "%TEMP%" mkdir "%TEMP%"
if not exist "node_modules\pkg\package.json" (
    echo Installing locked desktop dependencies...
    call npm ci
    if errorlevel 1 exit /b 1
)

echo Building ClipShare.exe...
call npm run build:exe
if errorlevel 1 exit /b 1
echo Building native ClipShare window...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "native\build-window.ps1"
if errorlevel 1 exit /b 1

set "MAKENSIS="
if exist "%ProgramFiles(x86)%\NSIS\makensis.exe" set "MAKENSIS=%ProgramFiles(x86)%\NSIS\makensis.exe"
if not defined MAKENSIS if exist "%ProgramFiles%\NSIS\makensis.exe" set "MAKENSIS=%ProgramFiles%\NSIS\makensis.exe"
if not defined MAKENSIS for /f "delims=" %%P in ('where makensis 2^>nul') do set "MAKENSIS=%%P"

if not defined MAKENSIS (
    echo makensis not found in PATH. Install NSIS to build ClipShare-Setup-1.0.0.exe.
    exit /b 1
)

echo Building NSIS installer...
"%MAKENSIS%" installer\clipshare.nsi
if errorlevel 1 exit /b 1
echo Build complete: ClipShare.exe and ClipShare-Setup-1.0.0.exe
exit /b 0
