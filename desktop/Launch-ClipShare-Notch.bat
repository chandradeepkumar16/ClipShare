@echo off
title ClipShare PC Companion - Dynamic Island UI
cd /d "%~dp0"

:: Backup original UI once (if not already backed up)
if not exist "public\index.html.bak" (
  copy /Y "public\index.html" "public\index.html.bak" >nul
)

:: Restore original from backup if a clean restore is requested
if /I "%1"=="restore" (
  if exist "public\index.html.bak" (
    copy /Y "public\index.html.bak" "public\index.html" >nul
    echo Restored original UI.
    pause
    exit /b
  )
)

:: Kill any lingering instance using port 52520
for /f "tokens=5" %%a in ('netstat -aon ^| findstr :52520') do (
  taskkill /f /pid %%a >nul 2>&1
)

echo Starting ClipShare PC Service (Windows Notch UI)...
node server.js
pause
