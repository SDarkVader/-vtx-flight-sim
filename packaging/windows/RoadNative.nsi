Target amd64-unicode
Unicode True
RequestExecutionLevel user
SetCompressor /SOLID lzma

!include "MUI2.nsh"
!include "x64.nsh"
!define PRODUCT "Vaderland Road Recovery"
!define APP "VTX Native Flight.exe"
!define PRODUCT_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\VaderlandRoadNative-${BUILD_ID}"
!define SHORTCUT "${PRODUCT} ${BUILD_ID}.lnk"

Name "${PRODUCT}"
OutFile "${OUTPUT_FILE}"
InstallDir "$LOCALAPPDATA\VTX\Applications\RoadNative-${BUILD_ID}"

!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "Vaderland requires 64-bit Windows." /SD IDOK
    SetErrorLevel 2
    Quit
  ${EndIf}
  SetRegView 64
  ReadRegStr $0 HKCU "${PRODUCT_KEY}" "InstallLocation"
  StrCmp $0 "" init_done
  MessageBox MB_ICONSTOP "This build is already installed. Use its Start menu shortcut." /SD IDOK
  SetErrorLevel 2
  Quit
  init_done:
FunctionEnd

Section "Vaderland"
  SetShellVarContext current
  ClearErrors
  FindFirst $0 $1 "$INSTDIR\*"
  IfErrors copy_files
  check_entry:
    StrCmp $1 "." next_entry
    StrCmp $1 ".." next_entry
    FindClose $0
    MessageBox MB_ICONSTOP "Choose a new or empty installation directory." /SD IDOK
    SetErrorLevel 2
    Quit
  next_entry:
    ClearErrors
    FindNext $0 $1
    IfErrors directory_empty check_entry
  directory_empty:
    FindClose $0
  copy_files:
    ClearErrors
    SetOutPath "$INSTDIR"
    SetOverwrite try
    File /r "${STAGE_DIR}\*"
    IfErrors install_failed
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    IfErrors install_failed
    CreateDirectory "$SMPROGRAMS\VTX"
    IfErrors install_failed
    CreateShortcut "$SMPROGRAMS\VTX\${SHORTCUT}" "$INSTDIR\${APP}"
    IfErrors shortcut_failed
    WriteRegStr HKCU "${PRODUCT_KEY}" "InstallLocation" "$INSTDIR"
    IfErrors shortcut_failed
    WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayName" "${PRODUCT} (${BUILD_ID})"
    WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayVersion" "${BUILD_ID}"
    WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayIcon" "$INSTDIR\${APP}"
    WriteRegStr HKCU "${PRODUCT_KEY}" "UninstallString" '$\"$INSTDIR\Uninstall.exe$\"'
    WriteRegDWORD HKCU "${PRODUCT_KEY}" "NoModify" 1
    WriteRegDWORD HKCU "${PRODUCT_KEY}" "NoRepair" 1
    IfErrors registration_failed
    Goto install_done
  registration_failed:
    DeleteRegKey HKCU "${PRODUCT_KEY}"
  shortcut_failed:
    Delete "$SMPROGRAMS\VTX\${SHORTCUT}"
  install_failed:
    ; The destination was empty when installation began. Remove only the
    ; recorded payload and leave the destination directory available for retry.
    SetOutPath "$TEMP"
    !include "${UNINSTALL_FILES}"
    Delete "$INSTDIR\Uninstall.exe"
    MessageBox MB_ICONSTOP "Vaderland could not finish installing. Check the destination and available disk space." /SD IDOK
    SetErrorLevel 2
    Quit
  install_done:
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  SetRegView 64
  SetOutPath "$TEMP"
  ReadRegStr $0 HKCU "${PRODUCT_KEY}" "InstallLocation"
  StrCmp $0 $INSTDIR remove_registration
  Goto delete_files
  remove_registration:
    Delete "$SMPROGRAMS\VTX\${SHORTCUT}"
    RMDir "$SMPROGRAMS\VTX"
    DeleteRegKey HKCU "${PRODUCT_KEY}"
  delete_files:
    !include "${UNINSTALL_FILES}"
    Delete "$INSTDIR\Uninstall.exe"
    RMDir "$INSTDIR"
SectionEnd
