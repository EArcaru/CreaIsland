; Instalador de CreaIsland (Inno Setup 6). Se compila con tools\crear-instalador.ps1.
#ifndef Exe
  #define Exe "..\app\CreaIsland.exe"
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
SetupIconFile=..\creaisland.ico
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
var
  Installed: String; // version ya instalada, vacia si no hay

// La busca en el propio .exe: sirve igual si se instalo con Setup o con Instalar.bat.
function FindInstalled(var Packed: Int64): Boolean;
var
  Path: String;
begin
  Path := ExpandConstant('{autopf}\CreaIsland\CreaIsland.exe');
  if not FileExists(Path) then Path := ExpandConstant('{localappdata}\Programs\CreaIsland\CreaIsland.exe');
  Result := GetPackedVersion(Path, Packed) and GetVersionNumbersString(Path, Installed);
  if Result then Installed := Copy(Installed, 1, RPos('.', Installed) - 1);
end;

function InitializeSetup: Boolean;
var
  Old, New: Int64;
  Order: Integer;
begin
  Result := True;
  if not FindInstalled(Old) then exit;
  StrToVersion('{#FullVersion}', New);
  Order := ComparePackedVersion(Old, New);
  if Order > 0 then begin
    SuppressibleMsgBox('Ya tienes CreaIsland ' + Installed + ', que es más nueva que la {#Version} de este instalador.' + #13#10#13#10 +
      'No se cambió nada. Si quieres volver a la {#Version}, desinstala antes la actual.', mbInformation, MB_OK, IDOK);
    Result := False;
  end else if Order = 0 then
    Result := SuppressibleMsgBox('CreaIsland {#Version} ya está instalada.' + #13#10#13#10 +
      '¿Quieres repararla? Se vuelven a copiar los archivos y se conservan tus preferencias.', mbConfirmation, MB_YESNO, IDYES) = IDYES;
end;

procedure InitializeWizard;
begin
  if Installed = '' then exit;
  if Installed = '{#Version}' then begin
    WizardForm.WelcomeLabel1.Caption := 'Reparar CreaIsland {#Version}';
    WizardForm.WelcomeLabel2.Caption := 'Se volverán a copiar los archivos de la app.';
  end else begin
    WizardForm.WelcomeLabel1.Caption := 'Actualizar CreaIsland';
    WizardForm.WelcomeLabel2.Caption := 'Tienes la versión ' + Installed + '. Se actualizará a la {#Version}.';
  end;
  WizardForm.WelcomeLabel2.Caption := WizardForm.WelcomeLabel2.Caption + #13#10#13#10 +
    'Tus preferencias se conservan. Si la isla está abierta, se cerrará y volverá a abrirse sola.' + #13#10#13#10 + 'Haz clic en Siguiente para continuar.';
end;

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
