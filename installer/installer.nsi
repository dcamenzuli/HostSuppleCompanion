Unicode true
RequestExecutionLevel admin

!include "MUI2.nsh"

!define APP_NAME "Supple Companion Host"
!define APP_VERSION "0.2.2"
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

  DetailPrint "Checking for an existing service..."
  nsExec::ExecToStack 'sc.exe query ${SERVICE_NAME}'
  Pop $ServiceCode
  Pop $InitOutput
  StrCmp $ServiceCode "0" 0 no_existing_service
    DetailPrint "Stopping existing service..."
    nsExec::ExecToStack 'sc.exe stop ${SERVICE_NAME}'
    Pop $ServiceCode
    Pop $InitOutput
    Sleep 1200
    nsExec::ExecToStack 'sc.exe delete ${SERVICE_NAME}'
    Pop $ServiceCode
    Pop $InitOutput
    Sleep 800
  no_existing_service:

  File "..\target\release\supple-companion-host.exe"
  File "..\Host_Checker.ps1"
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
  nsExec::ExecToStack 'sc.exe create ${SERVICE_NAME} binPath= "\"$INSTDIR\supple-companion-host.exe\" service" start= auto DisplayName= "${SERVICE_DISPLAY}"'
  Pop $ServiceCode
  Pop $InitOutput
  StrCmp $ServiceCode "0" service_created
    MessageBox MB_ICONSTOP "Could not install the Windows service.$\r$\n$InitOutput"
    Abort
  service_created:

  DetailPrint "Adding firewall rule for local network access..."
  nsExec::ExecToStack 'netsh advfirewall firewall delete rule name="${APP_NAME}"'
  Pop $ServiceCode
  Pop $InitOutput
  nsExec::ExecToStack 'netsh advfirewall firewall add rule name="${APP_NAME}" dir=in action=allow protocol=TCP localport=${DEFAULT_PORT} profile=private,domain program="$INSTDIR\supple-companion-host.exe"'
  Pop $ServiceCode
  Pop $InitOutput
  StrCmp $ServiceCode "0" firewall_ok
    MessageBox MB_ICONEXCLAMATION "Could not add the firewall rule. Allow TCP port ${DEFAULT_PORT} on the private network manually.$\r$\n$InitOutput"
  firewall_ok:

  DetailPrint "Starting service..."
  nsExec::ExecToStack 'sc.exe start ${SERVICE_NAME}'
  Pop $ServiceCode
  Pop $InitOutput
  StrCmp $ServiceCode "0" service_started
    MessageBox MB_ICONSTOP "The service was installed but did not start.$\r$\n$InitOutput$\r$\nCheck $DataDir\host.log."
    Abort
  service_started:
  Sleep 1000
  nsExec::ExecToStack 'sc.exe query ${SERVICE_NAME}'
  Pop $ServiceCode
  Pop $InitOutput
  DetailPrint "$InitOutput"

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

  nsExec::ExecToStack 'sc.exe query ${SERVICE_NAME}'
  Pop $ServiceCode
  Pop $InitOutput
  StrCmp $ServiceCode "0" 0 uninstall_no_service
    nsExec::ExecToStack 'sc.exe stop ${SERVICE_NAME}'
    Pop $ServiceCode
    Pop $InitOutput
    Sleep 1500
    nsExec::ExecToStack 'sc.exe delete ${SERVICE_NAME}'
    Pop $ServiceCode
    Pop $InitOutput
    Sleep 1000
  uninstall_no_service:
  nsExec::ExecToStack 'netsh advfirewall firewall delete rule name="${APP_NAME}"'
  Pop $ServiceCode
  Pop $InitOutput

  Delete "$INSTDIR\supple-companion-host.exe"
  Delete "$INSTDIR\Host_Checker.ps1"
  Delete "$INSTDIR\README.md"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKLM "${UNINST_KEY}"

  MessageBox MB_ICONINFORMATION "The host service was removed. Data and configuration in $DataDir were kept."
SectionEnd
