!include "MUI2.nsh"
!include "LogicLib.nsh"

Name "ClipShare"
OutFile "..\ClipShare-Setup-1.0.0.exe"
InstallDir "$LOCALAPPDATA\Programs\ClipShare"
InstallDirRegKey HKCU "Software\ClipShare" "InstallDir"
RequestExecutionLevel admin

Function .onInit
    SetShellVarContext current
FunctionEnd

!define MUI_ABORTWARNING
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

Section "ClipShare" SecMain
    SetOutPath "$INSTDIR"
    File "..\ClipShare.exe"
    File "..\ClipShareWindow.exe"
    File "..\Microsoft.Web.WebView2.Core.dll"
    File "..\Microsoft.Web.WebView2.Wpf.dll"
    File "..\WebView2Loader.dll"
    File "ClipShare-Silent.vbs"
    File "..\Run-Silent.vbs"
    File "..\Launch-ClipShare.bat"
    File "..\toast.ps1"
    File "..\native-notification.ps1"
    File "..\register-notification-app.ps1"
    File "..\clipboard_monitor.ps1"
    File "..\notch.ps1"
    File "..\media_control.ps1"
    File "..\uninstall.ps1"
    File "..\Uninstall-ClipShare.bat"
    SetOutPath "$INSTDIR\public"
    File /r "..\public\*.*"
    SetOutPath "$INSTDIR\browser-extension"
    File /r "..\browser-extension\*.*"

    ; Explicit LAN rules avoid the first-run firewall prompt being dismissed.
    nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="ClipShare TCP"'
    Pop $0
    nsExec::ExecToLog 'netsh advfirewall firewall add rule name="ClipShare TCP" dir=in action=allow program="$INSTDIR\ClipShare.exe" protocol=TCP localport=52520 remoteip=localsubnet profile=any enable=yes'
    Pop $0
    nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="ClipShare UDP"'
    Pop $0
    nsExec::ExecToLog 'netsh advfirewall firewall add rule name="ClipShare UDP" dir=in action=allow program="$INSTDIR\ClipShare.exe" protocol=UDP localport=52520 remoteip=localsubnet profile=any enable=yes'
    Pop $0
    nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="ClipShare mDNS"'
    Pop $0
    nsExec::ExecToLog 'netsh advfirewall firewall add rule name="ClipShare mDNS" dir=in action=allow program="$INSTDIR\ClipShare.exe" protocol=UDP localport=5353 remoteip=localsubnet profile=any enable=yes'
    Pop $0

    WriteUninstaller "$INSTDIR\Uninstall.exe"

    ; Start Menu shortcuts (launch silently without console window)
    CreateDirectory "$SMPROGRAMS\ClipShare"
    CreateShortcut "$SMPROGRAMS\ClipShare\ClipShare.lnk" "wscript.exe" '"$INSTDIR\ClipShare-Silent.vbs"' "$INSTDIR\ClipShare.exe" 0
    nsExec::ExecToLog 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\register-notification-app.ps1" -Shortcut "$SMPROGRAMS\ClipShare\ClipShare.lnk" -AppId "ClipShare.Desktop" -DisplayName "ClipShare"'
    Pop $0
    WriteRegStr HKCU "Software\Classes\AppUserModelId\ClipShare.Desktop" "DisplayName" "ClipShare"
    CreateShortcut "$SMPROGRAMS\ClipShare\Uninstall ClipShare.lnk" "$INSTDIR\Uninstall.exe"

    ; Add/Remove Programs (Windows Settings -> Installed Apps) registry entries
    WriteRegStr HKCU "Software\ClipShare" "InstallDir" "$INSTDIR"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "DisplayName" "ClipShare"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "DisplayIcon" "$INSTDIR\ClipShare.exe"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "QuietUninstallString" '"$INSTDIR\Uninstall.exe" /S'
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "DisplayVersion" "1.0.0"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "Publisher" "ClipShare"
    WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "NoModify" 1
    WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "NoRepair" 1

    ; Auto-start on Windows login (silent)
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ClipShare" 'wscript.exe "$INSTDIR\ClipShare-Silent.vbs" --notch-on-startup'
SectionEnd

Section "Uninstall"
    DetailPrint "Stopping running ClipShare processes and background services..."
    CopyFiles /SILENT "$INSTDIR\uninstall.ps1" "$TEMP\clipshare_nsis_uninstall.ps1"
    nsExec::ExecToLog 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$TEMP\clipshare_nsis_uninstall.ps1" -Silent -InstallDir "$INSTDIR" -SelfCleanupScriptPath "$TEMP\clipshare_nsis_uninstall.ps1"'
    Pop $0

    DetailPrint "Removing remaining NSIS registrations and shortcuts..."
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ClipShare"
    DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare"
    DeleteRegKey HKCU "Software\ClipShare"
    DeleteRegKey HKCU "Software\Classes\AppUserModelId\ClipShare.Desktop"

    Delete "$SMPROGRAMS\ClipShare\ClipShare.lnk"
    Delete "$SMPROGRAMS\ClipShare\Uninstall.lnk"
    Delete "$SMPROGRAMS\ClipShare\Uninstall ClipShare.lnk"
    RMDir "$SMPROGRAMS\ClipShare"

    RMDir /r "$INSTDIR\public"
    RMDir /r "$INSTDIR\browser-extension"
    Delete "$INSTDIR\ClipShare.exe"
    Delete "$INSTDIR\ClipShareWindow.exe"
    Delete "$INSTDIR\Microsoft.Web.WebView2.Core.dll"
    Delete "$INSTDIR\Microsoft.Web.WebView2.Wpf.dll"
    Delete "$INSTDIR\WebView2Loader.dll"
    Delete "$INSTDIR\ClipShare-Silent.vbs"
    Delete "$INSTDIR\Run-Silent.vbs"
    Delete "$INSTDIR\Launch-ClipShare.bat"
    Delete "$INSTDIR\toast.ps1"
    Delete "$INSTDIR\native-notification.ps1"
    Delete "$INSTDIR\register-notification-app.ps1"
    Delete "$INSTDIR\clipboard_monitor.ps1"
    Delete "$INSTDIR\notch.ps1"
    Delete "$INSTDIR\media_control.ps1"
    Delete "$INSTDIR\uninstall.ps1"
    Delete "$INSTDIR\Uninstall-ClipShare.bat"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"

    ${If} $0 != 0
        MessageBox MB_ICONEXCLAMATION|MB_OK "ClipShare uninstalled, but some files or entries were still locked. Please close any open ClipShare folders or restart Windows."
    ${EndIf}
SectionEnd
