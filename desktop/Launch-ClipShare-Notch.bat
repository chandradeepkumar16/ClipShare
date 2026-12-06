@echo off
setlocal
cd /d "%~dp0"
if not exist "%~dp0Run-Silent.vbs" (
  echo ClipShare launcher is missing: Run-Silent.vbs
  exit /b 1
)
start "" wscript.exe "%~dp0Run-Silent.vbs"
exit /b 0
