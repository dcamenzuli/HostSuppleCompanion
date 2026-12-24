Unicode true
RequestExecutionLevel admin

!include "MUI2.nsh"

!define APP_NAME "Supple Companion Host"
!define APP_VERSION "0.2.0"
!define SERVICE_NAME "SuppleCompanionHost"
!define SERVICE_DISPLAY "Supple Companion Host"
!define DEFAULT_PORT 47832
!define UNINST_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\SuppleCompanionHost"

Name "${APP_NAME}"
OutFile "..\release\HostSuppleCompanion-Setup-${APP_VERSION}.exe"
InstallDir "$PROGRAMFILES64\${APP_NAME}"
InstallDirRegKey HKLM "${UNINST_KEY}" "InstallLocation"
ShowInstDetails show
ShowUninstDetails show

Var ProgDataRoot
Var DataDir
Var InitCode
Var InitOutput
Var ServiceCode

!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_SHOWREADME "$DataDir\connection.txt"
!define MUI_FINISHPAGE_SHOWREADME_TEXT "Show connection details (URL and token)"
!define MUI_FINISHPAGE_SHOWREADME_NOTCHECKED

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "English"

Function .onInit
  ReadEnvStr $ProgDataRoot "ProgramData"
  StrCmp $ProgDataRoot "" 0 +2
  StrCpy $ProgDataRoot "C:\ProgramData"
  StrCpy $DataDir "$ProgDataRoot\SuppleCompanionHost"
FunctionEnd

Section "Install" SecMain
  SetShellVarContext all
  SetOutPath "$INSTDIR"

  DetailPrint "Stopping existing service if present..."
  nsExec::ExecToLog 'sc.exe stop ${SERVICE_NAME}'
  Pop $ServiceCode
  Sleep 1200
  nsExec::ExecToLog 'sc.exe delete ${SERVICE_NAME}'
  Pop $ServiceCode
  Sleep 800

  File "..\target\release\supple-companion-host.exe"
  File "..\README.md"
  WriteUninstaller "$INSTDIR\Uninstall.exe"

  CreateDirectory "$DataDir"

  DetailPrint "Creating host configuration and access token..."
  nsExec::ExecToStack '"$INSTDIR\supple-companion-host.exe" init'
  Pop $InitCode
  Pop $InitOutput
  DetailPrint "$InitOutput"
  StrCmp $InitCode "0" init_ok
    MessageBox MB_ICONSTOP "Could not create the host configuration. Setup will stop."
    Abort
  init_ok:

  DetailPrint "Installing Windows service..."
  nsExec::ExecToLog 'sc.exe create ${SERVICE_NAME} binPath= "$\"$INSTDIR\supple-companion-host.exe$\" service" start= auto DisplayName= "${SERVICE_DISPLAY}"'
  Pop $ServiceCode
  DetailPrint "sc create exited with $ServiceCode"

  DetailPrint "Adding firewall rule for local network access..."
  nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="${APP_NAME}"'
  nsExec::ExecToLog 'netsh advfirewall firewall add rule name="${APP_NAME}" dir=in action=allow protocol=TCP localport=${DEFAULT_PORT} profile=private,domain program="$INSTDIR\supple-companion-host.exe"'

  DetailPrint "Starting service..."
  nsExec::ExecToLog 'sc.exe start ${SERVICE_NAME}'
  Pop $ServiceCode

  WriteRegStr HKLM "${UNINST_KEY}" "DisplayName" "${APP_NAME}"
  WriteRegStr HKLM "${UNINST_KEY}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKLM "${UNINST_KEY}" "Publisher" "Supple Companion"
  WriteRegStr HKLM "${UNINST_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${UNINST_KEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKLM "${UNINST_KEY}" "NoModify" 1
  WriteRegDWORD HKLM "${UNINST_KEY}" "NoRepair" 1
SectionEnd

Section "Uninstall"
  SetShellVarContext all
  ReadEnvStr $ProgDataRoot "ProgramData"
  StrCmp $ProgDataRoot "" 0 +2
  StrCpy $ProgDataRoot "C:\ProgramData"
  StrCpy $DataDir "$ProgDataRoot\SuppleCompanionHost"

  nsExec::ExecToLog 'sc.exe stop ${SERVICE_NAME}'
  Sleep 1500
  nsExec::ExecToLog 'sc.exe delete ${SERVICE_NAME}'
  Sleep 1000
  nsExec::ExecToLog 'netsh advfirewall firewall delete rule name="${APP_NAME}"'

  Delete "$INSTDIR\supple-companion-host.exe"
  Delete "$INSTDIR\README.md"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKLM "${UNINST_KEY}"

  MessageBox MB_ICONINFORMATION "The host service was removed. Data and configuration in $DataDir were kept."
SectionEnd
