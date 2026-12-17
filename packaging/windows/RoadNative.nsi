!ifdef X86_BOOTSTRAP
  ; Portable NSIS 3.13 uses the same Unicode setup stub as R02.
  Target x86-unicode
!else
  Target amd64-unicode
!endif
Unicode True
RequestExecutionLevel user
SetCompressor /SOLID lzma

!ifdef MERIDIAN
  ; Use the same six-size Windows icon as the EXE behind both launcher shortcuts.
  !define MUI_ICON "${__FILEDIR__}\..\..\native\ui\vtx_meridian.ico"
  !define MUI_UNICON "${MUI_ICON}"
!endif
!include "MUI2.nsh"
!include "x64.nsh"
!define APP "VTX Native Flight.exe"
!ifdef MERIDIAN
  !include "Win\COM.nsh"
  !include "Win\WinError.nsh"
  !define PRODUCT "VTX Meridian"
  !define PRODUCT_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\VTXMeridian-${BUILD_ID}"
  !define TARGET_DIR "$LOCALAPPDATA\VTX\Applications\Meridian-${BUILD_ID}"
  !define LAUNCHER "Play Meridian.cmd"
!else
  !define PRODUCT "Vaderland Road Recovery"
  !define PRODUCT_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\VaderlandRoadNative-${BUILD_ID}"
  !define TARGET_DIR "$LOCALAPPDATA\VTX\Applications\RoadNative-${BUILD_ID}"
!endif
!define SHORTCUT "${PRODUCT} ${BUILD_ID}.lnk"

Name "${PRODUCT} (${BUILD_ID})"
OutFile "${OUTPUT_FILE}"
InstallDir "${TARGET_DIR}"

!ifdef MERIDIAN
  !define MUI_WELCOMEPAGE_TEXT "Install ${PRODUCT} ${BUILD_ID} for your Windows account.$\r$\n$\r$\nSetup creates Start menu and desktop shortcuts. Older versions and their flight records stay separate. Use the matching version to reopen a historical save."
  !insertmacro MUI_PAGE_WELCOME
!else
  !insertmacro MUI_PAGE_DIRECTORY
!endif
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP "${PRODUCT} requires 64-bit Windows." /SD IDOK
    SetErrorLevel 2
    Quit
  ${EndIf}
  SetRegView 64
!ifdef MERIDIAN
  ; Each release is installed alongside older builds. Never redirect /D into
  ; another version, its user data, or a custom directory.
  SetShellVarContext current
  StrCmp $INSTDIR "${TARGET_DIR}" 0 conflict
  IfFileExists "$SMPROGRAMS\VTX\${SHORTCUT}" conflict
  IfFileExists "$DESKTOP\${SHORTCUT}" conflict
  ReadRegStr $0 HKCU "${PRODUCT_KEY}" "DisplayVersion"
  StrCmp $0 "" check_location
  conflict:
    MessageBox MB_ICONSTOP "A matching entry already exists or the destination was changed. Check ${PRODUCT} ${BUILD_ID} in Installed apps." /SD IDOK
    SetErrorLevel 2
    Quit
  check_location:
!endif
  ReadRegStr $0 HKCU "${PRODUCT_KEY}" "InstallLocation"
  StrCmp $0 "" init_done
  MessageBox MB_ICONSTOP "This build is already installed. Use its Start menu shortcut." /SD IDOK
  SetErrorLevel 2
  Quit
  init_done:
FunctionEnd

!ifdef MERIDIAN
  ; Setup rollback uses the same payload list without a registered uninstaller.
  !macro RemoveMeridianFile file
    !ifdef CHECK_REMOVAL
      Push "${file}"
      Call un.RemoveFile
      IfErrors incomplete
    !else
      Delete "${file}"
    !endif
  !macroend

  ; Missing payload members are normal on retries. Stop at any other error.
  Function un.RemoveFile
    Pop $9
    System::Call 'kernel32::DeleteFileW(w r9) i.r0 ?e'
    Pop $1
    ClearErrors
    StrCmp $0 1 done
    StrCmp $1 ${ERROR_FILE_NOT_FOUND} done
    StrCmp $1 ${ERROR_PATH_NOT_FOUND} done
    DetailPrint "Cannot remove $9 (Windows error $1)"
    SetErrors
    done:
  FunctionEnd

  ; Inspect the saved target without asking Windows to resolve or repair it.
  ; Unreadable links, different targets and custom arguments belong to the user.
  Function un.RemoveMeridianLink
    Pop $9
    ClearErrors
    IfFileExists "$9" 0 done
    StrCpy $0 0
    StrCpy $1 0
    StrCpy $5 0
    !insertmacro ComHlpr_CreateInProcInstance ${CLSID_ShellLink} ${IID_IShellLink} r0 ".r2"
    StrCmp $2 0 0 keep
    StrCmp $0 0 keep
    ${IUnknown::QueryInterface} $0 '("${IID_IPersistFile}",.r1).r2'
    StrCmp $2 0 0 release_link
    StrCmp $1 0 release_link
    ${IPersistFile::Load} $1 '(r9,${STGM_READ}).r2'
    StrCmp $2 0 0 release_file
    ${IShellLink::GetPath} $0 '(.r3,${NSIS_MAX_STRLEN},0,0).r2'
    StrCmp $2 0 0 release_file
    StrCmp $3 "$INSTDIR\${LAUNCHER}" 0 release_file
    ${IShellLink::GetWorkingDirectory} $0 '(.r3,${NSIS_MAX_STRLEN}).r2'
    StrCmp $2 0 0 release_file
    StrCmp $3 "$INSTDIR" 0 release_file
    ${IShellLink::GetArguments} $0 '(.r3,${NSIS_MAX_STRLEN}).r2'
    StrCmp $2 0 0 release_file
    StrCmp $3 "" 0 release_file
    StrCpy $5 1
    release_file:
      ${IUnknown::Release} $1 ""
    release_link:
      ${IUnknown::Release} $0 ""
      StrCmp $5 1 0 keep
      Push "$9"
      Call un.RemoveFile
      Return
    keep:
      DetailPrint "Keeping changed or unreadable shortcut $9"
    done:
      ClearErrors
  FunctionEnd
!endif

Section "${PRODUCT}"
  SetShellVarContext current
!ifdef MERIDIAN
  ; Claim a new folder atomically, also guarding two concurrent setup attempts.
  CreateDirectory "$LOCALAPPDATA\VTX\Applications"
  System::Call 'kernel32::CreateDirectoryW(w "$INSTDIR", p 0) i.r0'
  StrCmp $0 1 copy_files
  MessageBox MB_ICONSTOP "Cannot create a new folder for ${PRODUCT} ${BUILD_ID}. Existing files will be preserved." /SD IDOK
  SetErrorLevel 2
  Quit
!else
  ClearErrors
  FindFirst $0 $1 "$INSTDIR\*"
  IfErrors copy_files
  check_entry:
    StrCmp $1 "." next_entry
    StrCmp $1 ".." next_entry
    FindClose $0
    MessageBox MB_ICONSTOP "The destination must be empty. Existing files will be preserved." /SD IDOK
    SetErrorLevel 2
    Quit
  next_entry:
    ClearErrors
    FindNext $0 $1
    IfErrors directory_empty check_entry
  directory_empty:
    FindClose $0
!endif
  copy_files:
    ClearErrors
    SetOutPath "$INSTDIR"
    IfErrors install_failed
    SetOverwrite try
    File /r "${STAGE_DIR}\*"
    IfErrors install_failed
!ifdef MERIDIAN
    CopyFiles /SILENT "$INSTDIR\BUILD_MANIFEST.json" "$INSTDIR\R10_INITIAL.json"
    IfErrors install_failed
!endif
    WriteUninstaller "$INSTDIR\Uninstall.exe"
    IfErrors install_failed
    CreateDirectory "$SMPROGRAMS\VTX"
    IfErrors install_failed
!ifdef MERIDIAN
    ; SetOutPath supplies the working directory. Both entries use the same
    ; wrapper and the Godot application icon. Engineering is opt-in only.
    SetOutPath "$INSTDIR"
    CreateShortcut "$SMPROGRAMS\VTX\${SHORTCUT}" "$INSTDIR\${LAUNCHER}" "" "$INSTDIR\${APP}" 0
    IfErrors install_failed
    CreateShortcut "$DESKTOP\${SHORTCUT}" "$INSTDIR\${LAUNCHER}" "" "$INSTDIR\${APP}" 0
    IfErrors shortcut_failed
!else
    CreateShortcut "$SMPROGRAMS\VTX\${SHORTCUT}" "$INSTDIR\${APP}"
    IfErrors shortcut_failed
!endif
    WriteRegStr HKCU "${PRODUCT_KEY}" "InstallLocation" "$INSTDIR"
    IfErrors registration_failed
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
!ifdef MERIDIAN
    Delete "$DESKTOP\${SHORTCUT}"
!endif
  shortcut_failed:
    Delete "$SMPROGRAMS\VTX\${SHORTCUT}"
  install_failed:
    ; The destination was empty. Remove only the recorded payload.
    SetOutPath "$TEMP"
!ifdef MERIDIAN
    Delete "$INSTDIR\R10_INITIAL.json"
    Delete "$INSTDIR\R10_CHANNEL"
!endif
    !include "${UNINSTALL_FILES}"
    Delete "$INSTDIR\Uninstall.exe"
!ifdef MERIDIAN
    RMDir "$INSTDIR"
!endif
    MessageBox MB_ICONSTOP "${PRODUCT} could not finish installing. Check the destination and available disk space." /SD IDOK
    SetErrorLevel 2
    Quit
  install_done:
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  SetRegView 64
  SetOutPath "$TEMP"
  ReadRegStr $0 HKCU "${PRODUCT_KEY}" "InstallLocation"
!ifdef MERIDIAN
  ; A copied, unregistered or mismatched uninstaller has no deletion rights.
  StrCmp $INSTDIR "${TARGET_DIR}" 0 refuse
  StrCmp $0 $INSTDIR 0 refuse
  ReadRegStr $0 HKCU "${PRODUCT_KEY}" "DisplayVersion"
  StrCmp $0 "${BUILD_ID}" 0 refuse
  ClearErrors
  FileOpen $0 "$INSTDIR\R10_CHANNEL" r
  IfErrors refuse
  FileRead $0 $1
  FileSeek $0 0 CUR $2
  FileSeek $0 0 END $3
  FileClose $0
  IfErrors refuse
  StrCmp $2 $3 0 refuse
  StrCmpS $1 "${BUILD_ID}$\r$\n" +2
  StrCmpS $1 "${BUILD_ID}$\n" 0 refuse
  ; Fail before removing anything when the game or private simulator is in use.
  ; A previous interrupted pass may already have removed one executable.
  ReadRegStr $8 HKCU "${PRODUCT_KEY}" "RemovalStarted"
  !macro CheckIdle binary
    System::Call 'kernel32::CreateFileW(w "$INSTDIR\${binary}", i 0x40000000, i 0, p 0, i 3, i 0, p 0) p.r0 ?e'
    Pop $1
    ${If} $0 P= -1
      StrCmp $8 "${BUILD_ID}" 0 refuse
      StrCmp $1 ${ERROR_FILE_NOT_FOUND} +2
      StrCmp $1 ${ERROR_PATH_NOT_FOUND} 0 refuse
    ${Else}
      System::Call 'kernel32::CloseHandle(p r0)'
    ${EndIf}
  !macroend
  !insertmacro CheckIdle "${APP}"
  !insertmacro CheckIdle "runtime\pythonw.exe"
  !insertmacro CheckIdle "runtime\python.exe"
  Goto verified
  refuse:
    MessageBox MB_ICONSTOP "Close the game and check the installation of ${PRODUCT} ${BUILD_ID}. No files were removed." /SD IDOK
    SetErrorLevel 2
    Quit
  verified:
    ClearErrors
    StrCmp $8 "${BUILD_ID}" release_removed
    ExecWait '"$INSTDIR\maintenance\python.exe" -B "$INSTDIR\r10_update.py" cleanup' $0
    IfErrors incomplete
    StrCmp $0 "0" 0 incomplete
    release_removed:
    WriteRegStr HKCU "${PRODUCT_KEY}" "RemovalStarted" "${BUILD_ID}"
    IfErrors incomplete
    Push "$DESKTOP\${SHORTCUT}"
    Call un.RemoveMeridianLink
    IfErrors incomplete
    Push "$SMPROGRAMS\VTX\${SHORTCUT}"
    Call un.RemoveMeridianLink
    IfErrors incomplete
    RMDir "$SMPROGRAMS\VTX"
    !define CHECK_REMOVAL
    !insertmacro RemoveMeridianFile "$INSTDIR\R10_INITIAL.json"
    !include "${UNINSTALL_FILES}"
    !insertmacro RemoveMeridianFile "$INSTDIR\R10_CHANNEL"
    !undef CHECK_REMOVAL
    ClearErrors
    Delete "$INSTDIR\Uninstall.exe"
    IfErrors retain_identity
    DeleteRegKey HKCU "${PRODUCT_KEY}"
    IfErrors registration_stuck
    RMDir "$INSTDIR\game"
    RMDir "$INSTDIR"
    Goto removed
  registration_stuck:
    MessageBox MB_ICONSTOP "Windows could not clear the Installed apps entry for ${PRODUCT} ${BUILD_ID}. Its files have been removed." /SD IDOK
    SetErrorLevel 2
    Quit
  retain_identity:
    ; Restore the verified marker if the uninstaller itself is locked.
    FileOpen $0 "$INSTDIR\R10_CHANNEL" w
    IfErrors incomplete
    FileWrite $0 "${BUILD_ID}$\r$\n"
    FileClose $0
  incomplete:
    MessageBox MB_ICONSTOP "Removal stopped. Close any programs using this installation and retry from Installed apps. Your player data is separate." /SD IDOK
    SetErrorLevel 2
    Quit
  removed:
!else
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
!endif
SectionEnd
