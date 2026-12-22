; Per-user installer: no administrator prompt. Built by build.sh.
Unicode true
!include MUI2.nsh
!include WinVer.nsh
!define UNINST "Software\Microsoft\Windows\CurrentVersion\Uninstall\Agent Room"

Name "Agent Room"
OutFile "build/Agent-Room-Setup.exe"
InstallDir "$LOCALAPPDATA\Programs\Agent Room"
RequestExecutionLevel user
ManifestDPIAware true
SetCompressor zlib
BrandingText "Agent Room ${VERSION}"
VIProductVersion "${VERSION}.0"
VIAddVersionKey ProductName "Agent Room"
VIAddVersionKey FileDescription "Agent Room Setup"
VIAddVersionKey FileVersion "${VERSION}"
VIAddVersionKey ProductVersion "${VERSION}"
VIAddVersionKey LegalCopyright "MIT License"

!define MUI_ICON "build/icon.ico"
!define MUI_UNICON "build/icon.ico"
!define MUI_WELCOMEFINISHPAGE_BITMAP "build/side.bmp"
!define MUI_FINISHPAGE_TITLE "Agent Room is ready"
!define MUI_FINISHPAGE_TEXT "Claude Code sessions you start from now on will show up in the room.$\r$\n$\r$\nIt starts when you sign in to Windows. Right-click its taskbar icon to change that."
!define MUI_FINISHPAGE_RUN "$INSTDIR\AgentRoom.exe"
!define MUI_FINISHPAGE_RUN_TEXT "Open Agent Room"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE English

Function .onInit
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_ICONSTOP "Agent Room needs Windows 10 or newer." /SD IDOK
    Abort
  ${EndIf}
FunctionEnd

Section
  SetOutPath "$INSTDIR"
  ${If} ${FileExists} "$INSTDIR\AgentRoom.exe"
    ExecWait '"$INSTDIR\AgentRoom.exe" --quit'
  ${EndIf}
  File "build/AgentRoom.exe"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Agent Room.lnk" "$INSTDIR\AgentRoom.exe"
  WriteRegStr HKCU "${UNINST}" DisplayName "Agent Room"
  WriteRegStr HKCU "${UNINST}" DisplayVersion "${VERSION}"
  WriteRegStr HKCU "${UNINST}" DisplayIcon "$INSTDIR\AgentRoom.exe"
  WriteRegStr HKCU "${UNINST}" Publisher "Agent Room"
  WriteRegStr HKCU "${UNINST}" URLInfoAbout "https://agentroom.pro"
  WriteRegStr HKCU "${UNINST}" InstallLocation "$INSTDIR"
  WriteRegStr HKCU "${UNINST}" UninstallString '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "${UNINST}" QuietUninstallString '"$INSTDIR\Uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINST}" EstimatedSize ${SIZE_KB}
  WriteRegDWORD HKCU "${UNINST}" NoModify 1
  WriteRegDWORD HKCU "${UNINST}" NoRepair 1
SectionEnd

Section Uninstall
  ; Closes the app, removes the Claude Code hooks (other hooks are kept) and the sign-in entry.
  ExecWait '"$INSTDIR\AgentRoom.exe" --uninstall'
  Delete "$INSTDIR\AgentRoom.exe"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\Agent Room.lnk"
  RMDir /r "$LOCALAPPDATA\Agent Room"
  RMDir /r "$PROFILE\AgentRoom\browser-extension"
  RMDir "$PROFILE\AgentRoom"
  DeleteRegKey HKCU "Software\Agent Room"
  DeleteRegKey HKCU "${UNINST}"
SectionEnd
