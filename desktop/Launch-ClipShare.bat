@echo off
title ClipShare PC Companion
cd /d "%~dp0"

:: Kill any lingering instance using port 52520
for /f "tokens=5" %%a in ('netstat -aon ^| findstr :52520') do (
    taskkill /f /pid %%a >nul 2>&1
)

:: Run silently without leaving PowerShell / CMD window open
start "" "Run-Silent.vbs"
exit
