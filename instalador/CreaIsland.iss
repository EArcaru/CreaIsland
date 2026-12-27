; Instalador de CreaIsland (Inno Setup 6). Se compila con tools\crear-instalador.ps1.
#ifndef Exe
  #define Exe "..\app\CreaIsland.exe"
#endif
#ifndef Icono
  #define Icono "..\creaisland.ico"
#endif
#define FullVersion GetVersionNumbersString(Exe)
#define Version Copy(FullVersion, 1, RPos(".", FullVersion) - 1)
#define TaskName "CustomAIMonitorDynamicIsland"

[Setup]
AppId={{6F0E6B0B-7C0B-4B57-9C3E-2B1D5A4C8E71}
AppName=CreaIsland
AppVersion={#Version}
AppVerName=CreaIsland {#Version}
AppPublisher=EArcaru
AppPublisherURL=https://github.com/EArcaru/CreaIsland
AppSupportURL=https://github.com/EArcaru/CreaIsland/issues
VersionInfoVersion={#FullVersion}
VersionInfoProductName=CreaIsland
VersionInfoDescription=CreaIsland
; Carpeta fija: la app arranca elevada, asi que solo un administrador debe poder modificarla.
DefaultDirName={autopf}\CreaIsland
DisableDirPage=yes
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.18362
InfoBeforeFile=..\PRIVACIDAD.txt
SetupIconFile={#Icono}
UninstallDisplayIcon={app}\CreaIsland.exe
UsedUserAreasWarning=no
UsePreviousTasks=no
CloseApplications=no
WizardStyle=modern dark
WizardImageFile=portada.png
WizardSmallImageFile=icono.png
DisableWelcomePage=no
SolidCompression=yes
OutputBaseFilename=CreaIsland-Setup

[Languages]
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"

[Tasks]
Name: "escritorio"; Description: "Crear un icono en el escritorio"; GroupDescription: "CreaIsland se abrirá sola al iniciar Windows."; Flags: unchecked
; Al actualizar, la casilla empieza como el usuario la dejo en la bandeja.
Name: "caratulas"; Description: "Buscar en iTunes las carátulas que falten (envía artista y título)"; GroupDescription: "Privacidad:"; Check: not ArtDisabled
Name: "caratulasoff"; Description: "Buscar en iTunes las carátulas que falten (envía artista y título)"; GroupDescription: "Privacidad:"; Flags: unchecked; Check: ArtDisabled
Name: "pawnio"; Description: "Instalar PawnIO, controlador firmado para leer la temperatura de la CPU"; GroupDescription: "Componente opcional (se descarga de internet):"; Check: not PawnIOInstalled

[Files]
Source: "{#Exe}"; DestDir: "{app}"; DestName: "CreaIsland.exe"; Flags: ignoreversion
Source: "..\libs\*.dll"; DestDir: "{app}\libs"; Flags: ignoreversion
Source: "..\creaisland.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\tools\instalar.ps1"; DestDir: "{app}\tools"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\AVISOS-TERCEROS.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\PRIVACIDAD.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\CreaIsland"; Filename: "{sys}\schtasks.exe"; Parameters: "/Run /TN {#TaskName}"; IconFilename: "{app}\creaisland.ico"; Flags: runminimized
Name: "{autodesktop}\CreaIsland"; Filename: "{sys}\schtasks.exe"; Parameters: "/Run /TN {#TaskName}"; IconFilename: "{app}\creaisland.ico"; Flags: runminimized; Tasks: escritorio

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/F /IM CreaIsland.exe"; Flags: runhidden; RunOnceId: "Cerrar"
Filename: "{sys}\schtasks.exe"; Parameters: "/Delete /F /TN {#TaskName}"; Flags: runhidden; RunOnceId: "Tarea"

[UninstallDelete]
Type: filesandordirs; Name: "{localappdata}\CreaIsland"

[Code]
function PawnIOInstalled: Boolean;
begin
  Result := RegKeyExists(HKLM, 'SYSTEM\CurrentControlSet\Services\PawnIO');
end;

function ArtDisabled: Boolean;
var
  Config: AnsiString;
begin
  Result := LoadStringFromFile(ExpandConstant('{localappdata}\CreaIsland\config.json'), Config) and (Pos('"OnlineArt":false', Config) > 0);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM CreaIsland.exe', '', SW_HIDE, ewWaitUntilTerminated, Code);
  Sleep(800);
  Result := '';
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Code: Integer;
  Params: String;
begin
  if CurStep <> ssPostInstall then exit;
  // Sin elevar: las preferencias son del usuario, no del administrador que acepto el UAC.
  if WizardIsTaskSelected('caratulas or caratulasoff') then Params := '--caratulas=si' else Params := '--caratulas=no';
  ExecAsOriginalUser(ExpandConstant('{app}\CreaIsland.exe'), Params, '', SW_HIDE, ewWaitUntilTerminated, Code);
  Params := '-NoProfile -ExecutionPolicy Bypass -File "' + ExpandConstant('{app}\tools\instalar.ps1') + '" -Setup';
  if WizardIsTaskSelected('pawnio') then Params := Params + ' -PawnIO';
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Params, '', SW_HIDE, ewWaitUntilTerminated, Code) or (Code <> 0) then
    SuppressibleMsgBox('CreaIsland se copió, pero no se pudo configurar el inicio automático. Vuelve a ejecutar el instalador.', mbError, MB_OK, IDOK);
end;
