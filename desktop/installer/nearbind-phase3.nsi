!include "MUI2.nsh"
Name "Nearbind"
OutFile "..\Nearbind-Setup-3.0.18.exe"
InstallDir "$PROGRAMFILES64\Nearbind"
RequestExecutionLevel admin
Icon "..\icon.ico"
UninstallIcon "..\icon.ico"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  nsExec::ExecToStack 'powershell -NoProfile -Command "if (Get-Process NearBind -ErrorAction SilentlyContinue) { exit 1 }"'
  Pop $0
  Pop $1
  StrCmp $0 "1" 0 ready
    MessageBox MB_OK|MB_ICONEXCLAMATION "Quit the running NearBind application completely, then run this installer again."
    Abort
  ready:
FunctionEnd

Section "Nearbind Phase 3"
  SetOutPath "$INSTDIR"
  File "..\NearBind.exe"
  File "..\icon.ico"
  File "..\clipboard_monitor.ps1"
  File "..\notch.ps1"
  File "..\media_control.ps1"
  File "..\tray.ps1"
  File "..\uninstall.ps1"
  File "..\toast.ps1"
  File "..\native-notification.ps1"
  File "..\register-notification-app.ps1"
  SetOutPath "$INSTDIR\browser-extension"
  File /r "..\browser-extension\*.*"
  SetOutPath "$INSTDIR\public"
  File /r "..\public\*.*"
  nsExec::ExecToLog 'netsh advfirewall firewall add rule name="Nearbind Phase 3 TCP" dir=in action=allow program="$INSTDIR\NearBind.exe" protocol=TCP localport=52520 remoteip=localsubnet profile=any enable=yes'
  Pop $0
  nsExec::ExecToLog 'netsh advfirewall firewall add rule name="Nearbind Phase 3 UDP" dir=in action=allow program="$INSTDIR\NearBind.exe" protocol=UDP localport=52520 remoteip=localsubnet profile=any enable=yes'
  Pop $0
  CreateDirectory "$SMPROGRAMS\Nearbind"
  CreateShortcut "$SMPROGRAMS\Nearbind\Nearbind.lnk" "$INSTDIR\NearBind.exe" "--app-window" "$INSTDIR\icon.ico"
  CreateShortcut "$DESKTOP\Nearbind.lnk" "$INSTDIR\NearBind.exe" "--app-window" "$INSTDIR\icon.ico"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase3" "DisplayName" "Nearbind"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase3" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase3" "DisplayIcon" "$INSTDIR\icon.ico"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase3" "DisplayVersion" "3.0.18"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase3" "Publisher" "Nearbind"
SectionEnd

Section "Uninstall"
  nsExec::ExecToLog 'taskkill /T /F /IM NearBind.exe'
  Pop $0
  nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="Nearbind Phase 3 TCP"'
  Pop $0
  nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="Nearbind Phase 3 UDP"'
  Pop $0
  Delete "$DESKTOP\Nearbind.lnk"
  Delete "$SMPROGRAMS\Nearbind\Nearbind.lnk"
  RMDir "$SMPROGRAMS\Nearbind"
  RMDir /r "$INSTDIR\public"
  RMDir /r "$INSTDIR\browser-extension"
  Delete "$INSTDIR\NearBind.exe"
  Delete "$INSTDIR\icon.ico"
  Delete "$INSTDIR\clipboard_monitor.ps1"
  Delete "$INSTDIR\notch.ps1"
  Delete "$INSTDIR\media_control.ps1"
  Delete "$INSTDIR\tray.ps1"
  Delete "$INSTDIR\uninstall.ps1"
  DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "NearBindPhase3"
  Delete "$INSTDIR\toast.ps1"
  Delete "$INSTDIR\native-notification.ps1"
  Delete "$INSTDIR\register-notification-app.ps1"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase3"
SectionEnd
