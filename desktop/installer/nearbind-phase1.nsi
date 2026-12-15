!include "MUI2.nsh"
Name "Nearbind"
OutFile "..\Nearbind-Setup-1.0.0.exe"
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

Section "Nearbind Phase 1"
  SetOutPath "$INSTDIR"
  File "..\NearBind.exe"
  File "..\icon.ico"
  File "..\clipboard_monitor.ps1"
  File "..\toast.ps1"
  File "..\native-notification.ps1"
  File "..\register-notification-app.ps1"
  SetOutPath "$INSTDIR\public"
  File /r "..\public\*.*"
  nsExec::ExecToLog 'netsh advfirewall firewall add rule name="Nearbind Phase 1 TCP" dir=in action=allow program="$INSTDIR\NearBind.exe" protocol=TCP localport=52520 remoteip=localsubnet profile=any enable=yes'
  Pop $0
  nsExec::ExecToLog 'netsh advfirewall firewall add rule name="Nearbind Phase 1 UDP" dir=in action=allow program="$INSTDIR\NearBind.exe" protocol=UDP localport=52520 remoteip=localsubnet profile=any enable=yes'
  Pop $0
  CreateDirectory "$SMPROGRAMS\Nearbind"
  CreateShortcut "$SMPROGRAMS\Nearbind\Nearbind.lnk" "$INSTDIR\NearBind.exe" "--app-window" "$INSTDIR\icon.ico"
  CreateShortcut "$DESKTOP\Nearbind.lnk" "$INSTDIR\NearBind.exe" "--app-window" "$INSTDIR\icon.ico"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase1" "DisplayName" "Nearbind"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase1" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase1" "DisplayIcon" "$INSTDIR\icon.ico"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase1" "DisplayVersion" "1.0.0"
  WriteRegStr HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase1" "Publisher" "Nearbind"
SectionEnd

Section "Uninstall"
  nsExec::ExecToLog 'taskkill /F /IM NearBind.exe'
  Pop $0
  nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="Nearbind Phase 1 TCP"'
  Pop $0
  nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="Nearbind Phase 1 UDP"'
  Pop $0
  Delete "$DESKTOP\Nearbind.lnk"
  Delete "$SMPROGRAMS\Nearbind\Nearbind.lnk"
  RMDir "$SMPROGRAMS\Nearbind"
  RMDir /r "$INSTDIR\public"
  Delete "$INSTDIR\NearBind.exe"
  Delete "$INSTDIR\icon.ico"
  Delete "$INSTDIR\clipboard_monitor.ps1"
  Delete "$INSTDIR\toast.ps1"
  Delete "$INSTDIR\native-notification.ps1"
  Delete "$INSTDIR\register-notification-app.ps1"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKLM "Software\Microsoft\Windows\CurrentVersion\Uninstall\NearbindPhase1"
SectionEnd
