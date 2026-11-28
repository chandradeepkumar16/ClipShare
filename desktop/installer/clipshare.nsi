!include "MUI2.nsh"

Name "ClipShare"
OutFile "..\ClipShare-Setup-1.0.0.exe"
InstallDir "$LOCALAPPDATA\Programs\ClipShare"
InstallDirRegKey HKCU "Software\ClipShare" "InstallDir"
RequestExecutionLevel user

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
    File "ClipShare-Silent.vbs"
    File "..\toast.ps1"
    File "..\notch.ps1"
    File "..\media_control.ps1"
    SetOutPath "$INSTDIR\public"
    File /r "..\public\*.*"

    WriteUninstaller "$INSTDIR\Uninstall.exe"

    ; Start Menu shortcut (launch silently without console window)
    CreateDirectory "$SMPROGRAMS\ClipShare"
    CreateShortcut "$SMPROGRAMS\ClipShare\ClipShare.lnk" "wscript.exe" '"$INSTDIR\ClipShare-Silent.vbs"' "$INSTDIR\ClipShare.exe" 0
    CreateShortcut "$SMPROGRAMS\ClipShare\Uninstall.lnk" "$INSTDIR\Uninstall.exe"

    ; Add/Remove Programs registry
    WriteRegStr HKCU "Software\ClipShare" "InstallDir" "$INSTDIR"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "DisplayName" "ClipShare"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "UninstallString" '"$INSTDIR\Uninstall.exe"'
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "DisplayVersion" "1.0.0"
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" "Publisher" "ClipShare"

    ; Auto-start on Windows login (silent)
    WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ClipShare" 'wscript.exe "$INSTDIR\ClipShare-Silent.vbs"'
SectionEnd

Section "Uninstall"
    DeleteRegValue HKCU "Software\Microsoft\Windows\CurrentVersion\Run" "ClipShare"
    DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare"
    DeleteRegKey HKCU "Software\ClipShare"

    Delete "$SMPROGRAMS\ClipShare\ClipShare.lnk"
    Delete "$SMPROGRAMS\ClipShare\Uninstall.lnk"
    RMDir "$SMPROGRAMS\ClipShare"

    RMDir /r "$INSTDIR\public"
    Delete "$INSTDIR\ClipShare.exe"
    Delete "$INSTDIR\ClipShare-Silent.vbs"
    Delete "$INSTDIR\toast.ps1"
    Delete "$INSTDIR\notch.ps1"
    Delete "$INSTDIR\media_control.ps1"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
SectionEnd
