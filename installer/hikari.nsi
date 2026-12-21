; hikari for Windows: mpv and hikari in one installer, for whoever does not
; have mpv yet (with mpv already there, install/hikari.ps1 adds hikari to it).
;
; Built by tools/build-installer.sh, never by hand: it prepares the files
; (mpv, minisign.exe, and the portable_config next to mpv.exe as hikari.ps1
; installs it), writes the lists of them that this script includes from
; HIKARI_WORK, and defines:
;   HIKARI_VERSION     X.Y.Z or X.Y.Z+dev.<commit>
;   HIKARI_VI_VERSION  X.Y.Z.0, for the version resource
;   HIKARI_WORK        the build folder (files.nsh, unfiles.nsh, shipped-opts.nsh, icon.ico)
;
; It holds hikari twice, as hikari.ps1 installs it with uosc and with suji:
; files.nsh installs what both have, then only what the chosen interface
; ($HikariInterface) has: uosc (scripts\uosc, fonts\uosc_*) or suji
; (scripts\suji, script-opts\suji.conf), and the record of that install.
;   HIKARI_OUTFILE     the installer to write
;
; Per user, no administrator rights: %LOCALAPPDATA%\Programs\hikari by
; default, and everything it registers is under HKCU. What it changes outside
; its folder: the Start menu shortcut, the desktop shortcut (only if chosen),
; the uninstall entry, and, when "Open videos with hikari" is ticked (the
; default), hikari as an "Open with" choice for video files. Windows 10 and
; 11 do not let an app make itself the default for a file type: Windows asks
; the user, and nothing here tries to get around that.
;
; Updating: run a newer installer over the same folder (hikari-update.lua does
; it with /S /RELAUNCH, after checking its minisign signature). Files that a
; user may have changed are only installed when missing: the script-opts and
; choice files that hikari.ps1 keeps on update, mpv.conf and input.conf (whose
; hikari blocks hikari.ps1 -Action blocks brings up to date, and writes the
; Windows language into hikari-language.conf when it holds no choice). The
; hikari files an older version had and this one does not are removed first,
; as hikari.ps1 does, and so is the interface that was not chosen. The
; choices of the components page are remembered.
;
; Command line: /S silent (the components of the last install, or the
; defaults), /RELAUNCH with /S: start hikari again when done,
; /INTERFACE=uosc or /INTERFACE=suji: that interface instead of the last
; one (silent, another value fails with exit code 2), /D=<folder> (last,
; unquoted) another folder.

Unicode true
ManifestDPIAware true
SetCompressor /SOLID lzma
RequestExecutionLevel user

!ifndef HIKARI_VERSION | HIKARI_VI_VERSION | HIKARI_WORK | HIKARI_OUTFILE
  !error "Build it with tools/build-installer.sh"
!endif

!include MUI2.nsh
!include LogicLib.nsh
!include Sections.nsh
!include FileFunc.nsh
!include TextFunc.nsh

!define HIKARI_KEY "Software\hikari"
!define HIKARI_UNINSTALL_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\hikari"
!define HIKARI_PROGID "hikari.video"
!define HIKARI_URL "https://scepticg.github.io/hikari-mpv/"
; mpv opens with its window and no file (as from the Start menu).
!define HIKARI_RUN_ARGS "--player-operation-mode=pseudo-gui"

Name "hikari"
OutFile "${HIKARI_OUTFILE}"
InstallDir "$LOCALAPPDATA\Programs\hikari"
InstallDirRegKey HKCU "${HIKARI_KEY}" "InstallDir"
BrandingText "hikari ${HIKARI_VERSION}"
ShowInstDetails show
ShowUninstDetails show

; The same keys in every build (product name and version).
VIProductVersion "${HIKARI_VI_VERSION}"
VIFileVersion "${HIKARI_VI_VERSION}"
VIAddVersionKey /LANG=0 "ProductName" "hikari"
VIAddVersionKey /LANG=0 "ProductVersion" "${HIKARI_VERSION}"
VIAddVersionKey /LANG=0 "FileVersion" "${HIKARI_VERSION}"
VIAddVersionKey /LANG=0 "FileDescription" "hikari installer (mpv with hikari)"
VIAddVersionKey /LANG=0 "CompanyName" "SCEPTICG"
VIAddVersionKey /LANG=0 "LegalCopyright" "hikari: MIT. mpv and the other parts: see THIRD-PARTY-NOTICES.txt"

!define MUI_ICON "${HIKARI_WORK}\icon.ico"
!define MUI_UNICON "${HIKARI_WORK}\icon.ico"
!define MUI_ABORTWARNING
!define MUI_COMPONENTSPAGE_SMALLDESC
!define MUI_WELCOMEPAGE_TEXT "$(HikariWelcome)"
!define MUI_FINISHPAGE_RUN "$INSTDIR\mpv.exe"
!define MUI_FINISHPAGE_RUN_PARAMETERS "${HIKARI_RUN_ARGS}"
!define MUI_FINISHPAGE_LINK "${HIKARI_URL}"
!define MUI_FINISHPAGE_LINK_LOCATION "${HIKARI_URL}"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_COMPONENTS
!define MUI_PAGE_CUSTOMFUNCTION_LEAVE HikariDirectoryLeave
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_COMPONENTS
!insertmacro MUI_UNPAGE_INSTFILES

; The languages of hikari that NSIS has; Windows' own language picks one,
; English otherwise (the first one).
!insertmacro MUI_LANGUAGE "English"
!insertmacro MUI_LANGUAGE "Spanish"
!insertmacro MUI_LANGUAGE "PortugueseBR"
!insertmacro MUI_LANGUAGE "Portuguese"
!insertmacro MUI_LANGUAGE "German"
!insertmacro MUI_LANGUAGE "French"
!insertmacro MUI_LANGUAGE "Italian"
!insertmacro MUI_LANGUAGE "Polish"
!insertmacro MUI_LANGUAGE "Romanian"
!insertmacro MUI_LANGUAGE "Russian"
!insertmacro MUI_LANGUAGE "Turkish"
!insertmacro MUI_LANGUAGE "Ukrainian"
!insertmacro MUI_LANGUAGE "SimpChinese"
!insertmacro MUI_LANGUAGE "TradChinese"
!include "languages.nsh"

; ---------------------------------------------------------------------------
; Video files: hikari as an "Open with" choice (per user)
; ---------------------------------------------------------------------------

!macro HikariForEachExtension MACRO
  !insertmacro ${MACRO} "mkv"
  !insertmacro ${MACRO} "mp4"
  !insertmacro ${MACRO} "m4v"
  !insertmacro ${MACRO} "webm"
  !insertmacro ${MACRO} "avi"
  !insertmacro ${MACRO} "mov"
  !insertmacro ${MACRO} "wmv"
  !insertmacro ${MACRO} "flv"
  !insertmacro ${MACRO} "ts"
  !insertmacro ${MACRO} "m2ts"
  !insertmacro ${MACRO} "mts"
  !insertmacro ${MACRO} "ogv"
  !insertmacro ${MACRO} "mpg"
  !insertmacro ${MACRO} "mpeg"
  !insertmacro ${MACRO} "3gp"
!macroend

!macro HikariAddExtension EXT
  WriteRegStr HKCU "Software\Classes\.${EXT}\OpenWithProgids" "${HIKARI_PROGID}" ""
  WriteRegStr HKCU "${HIKARI_KEY}\Capabilities\FileAssociations" ".${EXT}" "${HIKARI_PROGID}"
!macroend

; Only hikari's value goes; the keys only when nothing else is left in them
; (another program's choices and the user's defaults stay).
!macro HikariRemoveExtension EXT
  DeleteRegValue HKCU "Software\Classes\.${EXT}\OpenWithProgids" "${HIKARI_PROGID}"
  DeleteRegKey /ifempty HKCU "Software\Classes\.${EXT}\OpenWithProgids"
  DeleteRegKey /ifempty HKCU "Software\Classes\.${EXT}"
!macroend

!macro HikariRegisterVideos
  WriteRegStr HKCU "Software\Classes\${HIKARI_PROGID}" "" "Video (hikari)"
  WriteRegStr HKCU "Software\Classes\${HIKARI_PROGID}\DefaultIcon" "" '"$INSTDIR\mpv.exe",0'
  WriteRegStr HKCU "Software\Classes\${HIKARI_PROGID}\shell\open" "FriendlyAppName" "hikari"
  WriteRegStr HKCU "Software\Classes\${HIKARI_PROGID}\shell\open\command" "" '"$INSTDIR\mpv.exe" "%1"'
  WriteRegStr HKCU "${HIKARI_KEY}\Capabilities" "ApplicationName" "hikari"
  WriteRegStr HKCU "${HIKARI_KEY}\Capabilities" "ApplicationDescription" "mpv with the hikari theme"
  WriteRegStr HKCU "${HIKARI_KEY}\Capabilities" "ApplicationIcon" '"$INSTDIR\mpv.exe",0'
  !insertmacro HikariForEachExtension HikariAddExtension
  WriteRegStr HKCU "Software\RegisteredApplications" "hikari" "${HIKARI_KEY}\Capabilities"
!macroend

!macro HikariUnregisterVideos
  !insertmacro HikariForEachExtension HikariRemoveExtension
  DeleteRegValue HKCU "Software\RegisteredApplications" "hikari"
  DeleteRegKey /ifempty HKCU "Software\RegisteredApplications"
  DeleteRegKey HKCU "${HIKARI_KEY}\Capabilities"
  DeleteRegKey HKCU "Software\Classes\${HIKARI_PROGID}"
!macroend

; SHCNE_ASSOCCHANGED: Explorer reads the "Open with" lists again.
!macro HikariNotifyShell
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
!macroend

; ---------------------------------------------------------------------------
; Shared by the installer and the uninstaller
; ---------------------------------------------------------------------------

; mpv.exe of this folder must not be running: its files cannot be replaced
; then. A running program cannot be opened for writing. Silent (an update
; started by hikari-update.lua, which quits mpv right after): waits up to 30
; seconds for it to close, then gives up; started from hikari (/RELAUNCH),
; the user is told so (a message box without /SD shows even when silent),
; as nobody would see the exit code. Otherwise asks to close it.
; $HikariRelaunch is only set by the installer's .onInit.
Var HikariRelaunch
; The interface the files are installed with, uosc or suji (set in SecMain),
; and the section of the one ticked (for .onSelChange).
Var HikariInterface
Var HikariInterfaceSection
!macro HikariWaitForMpvBody
  StrCpy $R1 0
  ${Do}
    ${IfNot} ${FileExists} "$INSTDIR\mpv.exe"
      ${ExitDo}
    ${EndIf}
    ClearErrors
    FileOpen $R0 "$INSTDIR\mpv.exe" a
    ${IfNot} ${Errors}
      FileClose $R0
      ${ExitDo}
    ${EndIf}
    ${If} ${Silent}
      IntOp $R1 $R1 + 1
      ${If} $R1 > 30
        ${If} $HikariRelaunch == 1
          MessageBox MB_OK|MB_ICONEXCLAMATION "$(HikariMpvRunning)"
        ${EndIf}
        SetErrorLevel 3
        Abort "$(HikariMpvRunning)"
      ${EndIf}
      Sleep 1000
    ${ElseIf} ${Cmd} `MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "$(HikariMpvRunning)" IDCANCEL`
      SetErrorLevel 3
      Abort "$(HikariMpvRunning)"
    ${EndIf}
  ${Loop}
!macroend

Function HikariWaitForMpv
  !insertmacro HikariWaitForMpvBody
FunctionEnd

Function un.HikariWaitForMpv
  !insertmacro HikariWaitForMpvBody
FunctionEnd

; ---------------------------------------------------------------------------
; Installer
; ---------------------------------------------------------------------------

; $R0 = 1 when $INSTDIR is this installer's: its record says
; hikari_install=bundle, or it is the folder of the last install (InstallDir
; in HKCU). An uninstall.exe alone does not count: any program has one.
Function HikariOurFolder
  StrCpy $R0 0
  ClearErrors
  ReadRegStr $R1 HKCU "${HIKARI_KEY}" "InstallDir"
  ${IfNot} ${Errors}
  ${AndIf} $R1 != ""
  ${AndIf} $R1 == $INSTDIR
    StrCpy $R0 1
    Return
  ${EndIf}
  ClearErrors
  FileOpen $R1 "$INSTDIR\portable_config\hikari-installed.txt" r
  ${IfNot} ${Errors}
    ${Do}
      ClearErrors
      FileRead $R1 $R2
      ${If} ${Errors}
        ${ExitDo}
      ${EndIf}
      ${TrimNewLines} "$R2" $R2
      ${If} $R2 == "hikari_install=bundle"
        StrCpy $R0 1
        ${ExitDo}
      ${EndIf}
    ${Loop}
    FileClose $R1
  ${EndIf}
FunctionEnd

; $R0 = 1 when $INSTDIR holds an mpv that is not this installer's: it would
; be overwritten, and its config mixed with hikari's.
Function HikariOtherMpv
  StrCpy $R0 0
  ${If} ${FileExists} "$INSTDIR\mpv.exe"
    Call HikariOurFolder
    IntOp $R0 1 - $R0
  ${EndIf}
FunctionEnd

Function HikariDirectoryLeave
  Call HikariOtherMpv
  ${If} $R0 == 1
    MessageBox MB_OK|MB_ICONEXCLAMATION "$(HikariOtherMpv)"
    Abort
  ${EndIf}
FunctionEnd

; The script-opts/hikari-*.conf that this version does not have: what an older
; one left (hikari.ps1 removes them too). $1: the file name, $2: 1 if shipped.
!include "${HIKARI_WORK}\shipped-opts.nsh"
Function HikariRemoveStaleConfs
  FindFirst $0 $1 "$INSTDIR\portable_config\script-opts\hikari-*.conf"
  ${DoWhile} $1 != ""
    !insertmacro HikariShippedConf $1 $2
    ${If} $2 == 0
      Delete "$INSTDIR\portable_config\script-opts\$1"
      DetailPrint "Removed portable_config\script-opts\$1 (not in this version)"
    ${EndIf}
    FindNext $0 $1
  ${Loop}
  FindClose $0
FunctionEnd

; After every install, the hikari.ps1 of this version (not installed, only
; in $PLUGINSDIR) runs -Action blocks on portable_config, as an install with
; hikari.ps1 would do:
; - An mpv.conf or input.conf already there (an update; a reinstall after an
;   uninstall that kept the user's files; a folder with a portable_config of
;   the user's) is kept (files.nsh only installs them when missing), so it
;   writes hikari's blocks into them: new key bindings reach the user's file
;   and the user's own lines stay. On a new install they already have them,
;   and are left as they are.
; - hikari-language.conf with no choice in it (the copy files.nsh installs:
;   the language of the machine that built the installer is not the user's)
;   gets the Windows display language, byte for byte as hikari.ps1 writes it
;   (hikari's Lua scripts only read LC_ALL, LC_MESSAGES and LANG, which
;   Windows does not set). A choice of the user's is kept.
; - hikari-video.conf (files.nsh installs it when missing): each setting that
;   the user's own mpv.conf sets is turned off in it, and one it no longer
;   sets is turned back on, as hikari.ps1 does on an install.
; It finds the record files.nsh has just written. No network, no questions,
; no backup: -Action blocks only rewrites those four files (hikari-language.conf
; and hikari-video.conf each whole or not at all). If it fails, hikari.ps1 puts
; mpv.conf and input.conf back as they were (hikari-language.conf and
; hikari-video.conf are not put back), and the install goes on (hikari then
; speaks English until a language is chosen in it).
; $WINDIR\System32 is SysWOW64 for this 32-bit installer: the 32-bit Windows
; PowerShell 5.1, which runs hikari.ps1 the same.
Function HikariFinishConfig
  InitPluginsDir
  File "/oname=$PLUGINSDIR\hikari.ps1" "${HIKARI_WORK}\src\install\hikari.ps1"
  DetailPrint "Updating the hikari blocks of mpv.conf and input.conf, and the language"
  nsExec::ExecToLog '"$WINDIR\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$PLUGINSDIR\hikari.ps1" -Action blocks -Target "$INSTDIR\portable_config"'
  Pop $0
  ${If} $0 != 0
    DetailPrint "hikari.ps1 -Action blocks failed ($0): mpv.conf and input.conf left as they were"
  ${EndIf}
  Delete "$PLUGINSDIR\hikari.ps1"
FunctionEnd

Section "!$(SecMainName)" SecMain
  SectionIn RO
  Call HikariOtherMpv
  ${If} $R0 == 1
    SetErrorLevel 2
    Abort "$(HikariOtherMpv)"
  ${EndIf}
  Call HikariWaitForMpv
  Call HikariChosenInterface

  ; What an older version left: hikari's scripts and modules, uosc or suji
  ; and the Anime4K shaders are all installed again below; the user's own
  ; files in the same folders stay. Both interfaces go, so only the chosen one
  ; is there afterwards (uosc: scripts\uosc and fonts\uosc_*; suji:
  ; scripts\suji and script-opts\suji.conf; build-installer.sh stops if one
  ; of them has another file). hikari.ps1 sets aside the one not chosen
  ; instead: here both are always in the installer. Only in this installer's
  ; folder: a portable_config that is not its own is never cleaned (files.nsh
  ; only adds to it).
  Call HikariOurFolder
  ${If} $R0 == 1
    Delete "$INSTDIR\portable_config\scripts\hikari-*.lua"
    Delete "$INSTDIR\portable_config\script-modules\hikari-*.lua"
    RMDir /r "$INSTDIR\portable_config\scripts\uosc"
    Delete "$INSTDIR\portable_config\fonts\uosc_*"
    RMDir "$INSTDIR\portable_config\fonts"
    RMDir /r "$INSTDIR\portable_config\scripts\suji"
    Delete "$INSTDIR\portable_config\script-opts\suji.conf"
    Delete "$INSTDIR\portable_config\shaders\Anime4K_*.glsl"
    Call HikariRemoveStaleConfs
  ${EndIf}

  !include "${HIKARI_WORK}\files.nsh"
  Call HikariFinishConfig

  SetOutPath "$INSTDIR"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateShortcut "$SMPROGRAMS\hikari.lnk" "$INSTDIR\mpv.exe" "${HIKARI_RUN_ARGS}" "$INSTDIR\mpv.exe" 0

  WriteRegStr HKCU "${HIKARI_KEY}" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "${HIKARI_KEY}" "Version" "${HIKARI_VERSION}"
  WriteRegStr HKCU "${HIKARI_UNINSTALL_KEY}" "DisplayName" "hikari"
  WriteRegStr HKCU "${HIKARI_UNINSTALL_KEY}" "DisplayVersion" "${HIKARI_VERSION}"
  WriteRegStr HKCU "${HIKARI_UNINSTALL_KEY}" "Publisher" "SCEPTICG"
  WriteRegStr HKCU "${HIKARI_UNINSTALL_KEY}" "URLInfoAbout" "${HIKARI_URL}"
  WriteRegStr HKCU "${HIKARI_UNINSTALL_KEY}" "DisplayIcon" '"$INSTDIR\mpv.exe",0'
  WriteRegStr HKCU "${HIKARI_UNINSTALL_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${HIKARI_UNINSTALL_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${HIKARI_UNINSTALL_KEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${HIKARI_UNINSTALL_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${HIKARI_UNINSTALL_KEY}" "NoRepair" 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  IntFmt $0 "0x%08X" $0
  WriteRegDWORD HKCU "${HIKARI_UNINSTALL_KEY}" "EstimatedSize" "$0"
SectionEnd

; uosc or suji, one of the two (.onSelChange keeps it so). Only the choice:
; SecMain installs the files of the chosen one (HikariChosenInterface).
SectionGroup /e "$(SecInterfaceName)" SecInterface
  Section "$(SecUoscName)" SecUosc
  SectionEnd
  Section /o "$(SecSujiName)" SecSuji
  SectionEnd
SectionGroupEnd

Section "$(SecVideosName)" SecVideos
  !insertmacro HikariRegisterVideos
SectionEnd

Section /o "$(SecDesktopName)" SecDesktop
  CreateShortcut "$DESKTOP\hikari.lnk" "$INSTDIR\mpv.exe" "${HIKARI_RUN_ARGS}" "$INSTDIR\mpv.exe" 0
SectionEnd

; What was left unticked now is undone (an update can turn them off), and
; the choices are kept for the next update.
Section "-HikariChoices"
  WriteRegStr HKCU "${HIKARI_KEY}" "Interface" "$HikariInterface"
  ${If} ${SectionIsSelected} ${SecVideos}
    WriteRegDWORD HKCU "${HIKARI_KEY}" "Videos" 1
  ${Else}
    !insertmacro HikariUnregisterVideos
    WriteRegDWORD HKCU "${HIKARI_KEY}" "Videos" 0
  ${EndIf}
  ${If} ${SectionIsSelected} ${SecDesktop}
    WriteRegDWORD HKCU "${HIKARI_KEY}" "DesktopShortcut" 1
  ${Else}
    Delete "$DESKTOP\hikari.lnk"
    WriteRegDWORD HKCU "${HIKARI_KEY}" "DesktopShortcut" 0
  ${EndIf}
  !insertmacro HikariNotifyShell
SectionEnd

!insertmacro MUI_FUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${SecMain} "$(SecMainDesc)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SecInterface} "$(SecInterfaceDesc)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SecUosc} "$(SecUoscDesc)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SecSuji} "$(SecSujiDesc)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SecVideos} "$(SecVideosDesc)"
  !insertmacro MUI_DESCRIPTION_TEXT ${SecDesktop} "$(SecDesktopDesc)"
!insertmacro MUI_FUNCTION_DESCRIPTION_END

Function HikariChosenInterface
  ${If} ${SectionIsSelected} ${SecSuji}
    StrCpy $HikariInterface "suji"
  ${Else}
    StrCpy $HikariInterface "uosc"
  ${EndIf}
FunctionEnd

; uosc and suji work as radio buttons: ticking one unticks the other, and
; unticking the one ticked ticks it again.
Function .onSelChange
  !insertmacro StartRadioButtons $HikariInterfaceSection
    !insertmacro RadioButton ${SecUosc}
    !insertmacro RadioButton ${SecSuji}
  !insertmacro EndRadioButtons
FunctionEnd

Function .onInit
  ${GetParameters} $0
  StrCpy $HikariRelaunch 0
  ${If} ${Silent}
    ClearErrors
    ${GetOptions} $0 "/RELAUNCH" $1
    ${IfNot} ${Errors}
      StrCpy $HikariRelaunch 1
    ${EndIf}
  ${EndIf}
  ; /D= in quotes ("/D=C:\Users\Ana B\..."): mpv quotes an argument with a
  ; space, as hikari-update.lua passes the folder of the mpv.exe to update,
  ; and NSIS only reads /D= without quotes. Taken here; last, as /D= is.
  StrLen $1 $0
  StrCpy $2 0
  ${DoWhile} $2 < $1
    StrCpy $3 $0 4 $2
    ${If} $3 S== '"/D='
      IntOp $2 $2 + 4
      StrCpy $3 $0 "" $2
      StrCpy $4 $3 1 -1
      ${If} $4 == '"'
        StrCpy $3 $3 -1
      ${EndIf}
      ${If} $3 != ""
        StrCpy $INSTDIR $3
      ${EndIf}
      ${ExitDo}
    ${EndIf}
    IntOp $2 $2 + 1
  ${Loop}

  ; The interface: /INTERFACE=, else the one of the last install, else uosc.
  ; NSIS compares without case (/INTERFACE=SUJI too). The value ends at a
  ; space: GetOptions only ends it at " /", not at a quoted "/D=...".
  StrCpy $HikariInterfaceSection ${SecUosc}
  ClearErrors
  ReadRegStr $1 HKCU "${HIKARI_KEY}" "Interface"
  ${If} ${Errors}
    StrCpy $1 ""
  ${EndIf}
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/INTERFACE=" $2
  ${IfNot} ${Errors}
    StrCpy $3 0
    ${Do}
      StrCpy $4 $2 1 $3
      ${If} $4 == ""
      ${OrIf} $4 == " "
        ${ExitDo}
      ${EndIf}
      IntOp $3 $3 + 1
    ${Loop}
    StrCpy $2 $2 $3
    ${If} $2 == "uosc"
    ${OrIf} $2 == "suji"
      StrCpy $1 $2
    ${ElseIf} ${Silent}
      ; Silent, nobody would see the page to choose on.
      SetErrorLevel 2
      Abort
    ${EndIf}
  ${EndIf}
  ${If} $1 == "suji"
    !insertmacro UnselectSection ${SecUosc}
    !insertmacro SelectSection ${SecSuji}
    StrCpy $HikariInterfaceSection ${SecSuji}
  ${EndIf}

  ; The choices of the last install, when there was one.
  ClearErrors
  ReadRegDWORD $0 HKCU "${HIKARI_KEY}" "Videos"
  ${IfNot} ${Errors}
    ${If} $0 == 0
      !insertmacro UnselectSection ${SecVideos}
    ${Else}
      !insertmacro SelectSection ${SecVideos}
    ${EndIf}
  ${EndIf}
  ClearErrors
  ReadRegDWORD $0 HKCU "${HIKARI_KEY}" "DesktopShortcut"
  ${IfNot} ${Errors}
    ${If} $0 == 1
      !insertmacro SelectSection ${SecDesktop}
    ${Else}
      !insertmacro UnselectSection ${SecDesktop}
    ${EndIf}
  ${EndIf}
FunctionEnd

; $R0 = 1 when $R1 is only digits and dots, with a digit at each end (a
; version, as hikari-update.lua names its folders), 0 otherwise.
Function HikariIsVersionName
  StrCpy $R0 0
  StrLen $R2 $R1
  ${If} $R2 == 0
    Return
  ${EndIf}
  StrCpy $R3 0
  ${DoWhile} $R3 < $R2
    StrCpy $R4 $R1 1 $R3
    ${If} $R4 != "."
      ; One of 0123456789, or not a version.
      StrCpy $R6 0
      ${DoWhile} $R6 < 10
        ${If} $R4 == $R6
          ${ExitDo}
        ${EndIf}
        IntOp $R6 $R6 + 1
      ${Loop}
      ${If} $R6 == 10
        Return
      ${EndIf}
    ${EndIf}
    IntOp $R3 $R3 + 1
  ${Loop}
  StrCpy $R4 $R1 1
  StrCpy $R5 $R1 1 -1
  ${If} $R4 == "."
  ${OrIf} $R5 == "."
    Return
  ${EndIf}
  StrCpy $R0 1
FunctionEnd

; The installers that hikari-update.lua downloaded for earlier versions
; (%LOCALAPPDATA%\hikari\update\<X.Y.Z>) go; this version's folder stays,
; as this installer may be running from it (the next update removes it).
; Only folders named as a version. A link (junction or symbolic link,
; FILE_ATTRIBUTE_REPARSE_POINT) is never followed: only the link itself is
; removed (RMDir without /r), never what it points to.
; An update started by hikari-update.lua opens hikari again.
Function .onInstSuccess
  FindFirst $0 $1 "$LOCALAPPDATA\hikari\update\*"
  ${DoWhile} $1 != ""
    StrCpy $R1 $1
    Call HikariIsVersionName
    ${If} $R0 == 1
    ${AndIf} $1 != "${HIKARI_VERSION}"
      System::Call 'kernel32::GetFileAttributesW(w "$LOCALAPPDATA\hikari\update\$1") i .r2'
      ${If} $2 != -1
        IntOp $3 $2 & 0x400
        IntOp $4 $2 & 0x10
        ${If} $3 != 0
          RMDir "$LOCALAPPDATA\hikari\update\$1"
        ${ElseIf} $4 != 0
          RMDir /r "$LOCALAPPDATA\hikari\update\$1"
        ${EndIf}
      ${EndIf}
    ${EndIf}
    FindNext $0 $1
  ${Loop}
  FindClose $0
  ${If} $HikariRelaunch == 1
    Exec '"$INSTDIR\mpv.exe" ${HIKARI_RUN_ARGS}'
  ${EndIf}
FunctionEnd

; ---------------------------------------------------------------------------
; Uninstaller
; ---------------------------------------------------------------------------

Section "un.$(SecMainName)" UnSecMain
  SectionIn RO
  Call un.HikariWaitForMpv
  !include "${HIKARI_WORK}\unfiles.nsh"
  Delete "$INSTDIR\uninstall.exe"
  Delete "$SMPROGRAMS\hikari.lnk"
  Delete "$DESKTOP\hikari.lnk"
  !insertmacro HikariUnregisterVideos
  !insertmacro HikariNotifyShell
  DeleteRegKey HKCU "${HIKARI_UNINSTALL_KEY}"
  DeleteRegKey HKCU "${HIKARI_KEY}"
  ; The installers hikari-update.lua downloaded.
  RMDir /r "$LOCALAPPDATA\hikari\update"
  RMDir "$LOCALAPPDATA\hikari"
SectionEnd

; The user's settings, the continue watching list, saved positions: only when
; ticked. Left unticked, they stay in portable_config for a later install.
Section /o "un.$(UnSecDataName)" UnSecData
  RMDir /r "$INSTDIR\portable_config"
SectionEnd

Section "-un.HikariFolder"
  RMDir "$INSTDIR"
SectionEnd

!insertmacro MUI_UNFUNCTION_DESCRIPTION_BEGIN
  !insertmacro MUI_DESCRIPTION_TEXT ${UnSecMain} "$(UnSecMainDesc)"
  !insertmacro MUI_DESCRIPTION_TEXT ${UnSecData} "$(UnSecDataDesc)"
!insertmacro MUI_UNFUNCTION_DESCRIPTION_END
