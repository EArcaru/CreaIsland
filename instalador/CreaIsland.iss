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
; El idioma es el de Windows: español, o ingles en cualquier otro caso.
LanguageDetectionMethod=uilanguage
ShowLanguageDialog=no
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
Name: "en"; MessagesFile: "compiler:Default.isl"; InfoBeforeFile: "..\PRIVACY.txt"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"; InfoBeforeFile: "..\PRIVACIDAD.txt"

[CustomMessages]
es.Escritorio=Crear un icono en el escritorio
en.Escritorio=Create a desktop icon
es.Inicio=CreaIsland se abrirá sola al iniciar Windows.
en.Inicio=CreaIsland will open by itself when Windows starts.
es.Caratulas=Buscar en iTunes las carátulas que falten (envía artista y título)
en.Caratulas=Look up missing album art on iTunes (sends artist and title)
es.Privacidad=Privacidad:
en.Privacidad=Privacy:
es.PawnIO=Instalar PawnIO, controlador firmado para leer la temperatura de la CPU
en.PawnIO=Install PawnIO, a signed driver to read the CPU temperature
es.Opcional=Componente opcional (se descarga de internet):
en.Opcional=Optional component (downloaded from the internet):
es.MasNueva=Ya tienes CreaIsland %1, que es más nueva que la %2 de este instalador.%n%nNo se cambió nada. Si quieres volver a la %2, desinstala antes la actual.
en.MasNueva=You already have CreaIsland %1, which is newer than the %2 in this installer.%n%nNothing was changed. To go back to %2, uninstall the current one first.
es.MismaVersion=CreaIsland %1 ya está instalada.%n%n¿Quieres repararla? Se vuelven a copiar los archivos y se conservan tus preferencias.
en.MismaVersion=CreaIsland %1 is already installed.%n%nDo you want to repair it? Files are copied again and your preferences are kept.
es.Reparar=Reparar CreaIsland %1
en.Reparar=Repair CreaIsland %1
es.RepararTexto=Se volverán a copiar los archivos de la app.
en.RepararTexto=The app files will be copied again.
es.Actualizar=Actualizar CreaIsland
en.Actualizar=Update CreaIsland
es.ActualizarTexto=Tienes la versión %1. Se actualizará a la %2.
en.ActualizarTexto=You have version %1. It will be updated to %2.
es.Conserva=%n%nTus preferencias se conservan. Si la isla está abierta, se cerrará y volverá a abrirse sola.%n%nHaz clic en Siguiente para continuar.
en.Conserva=%n%nYour preferences are kept. If the island is open, it will close and open again by itself.%n%nClick Next to continue.
es.SinInicio=CreaIsland se copió, pero no se pudo configurar el inicio automático. Vuelve a ejecutar el instalador.
en.SinInicio=CreaIsland was copied, but automatic start could not be set up. Run the installer again.

[Tasks]
Name: "escritorio"; Description: "{cm:Escritorio}"; GroupDescription: "{cm:Inicio}"; Flags: unchecked
; Al actualizar, la casilla empieza como el usuario la dejo en la bandeja.
Name: "caratulas"; Description: "{cm:Caratulas}"; GroupDescription: "{cm:Privacidad}"; Check: not ArtDisabled
Name: "caratulasoff"; Description: "{cm:Caratulas}"; GroupDescription: "{cm:Privacidad}"; Flags: unchecked; Check: ArtDisabled
Name: "pawnio"; Description: "{cm:PawnIO}"; GroupDescription: "{cm:Opcional}"; Check: not PawnIOInstalled

[Files]
Source: "{#Exe}"; DestDir: "{app}"; DestName: "CreaIsland.exe"; Flags: ignoreversion
Source: "..\libs\*.dll"; DestDir: "{app}\libs"; Flags: ignoreversion
Source: "..\creaisland.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\tools\instalar.ps1"; DestDir: "{app}\tools"; Flags: ignoreversion
Source: "..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\AVISOS-TERCEROS.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\PRIVACIDAD.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\PRIVACY.txt"; DestDir: "{app}"; Flags: ignoreversion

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
    SuppressibleMsgBox(FmtMessage(CustomMessage('MasNueva'), [Installed, '{#Version}']), mbInformation, MB_OK, IDOK);
    Result := False;
  end else if Order = 0 then
    Result := SuppressibleMsgBox(FmtMessage(CustomMessage('MismaVersion'), ['{#Version}']), mbConfirmation, MB_YESNO, IDYES) = IDYES;
end;

procedure InitializeWizard;
begin
  if Installed = '' then exit;
  if Installed = '{#Version}' then begin
    WizardForm.WelcomeLabel1.Caption := FmtMessage(CustomMessage('Reparar'), ['{#Version}']);
    WizardForm.WelcomeLabel2.Caption := CustomMessage('RepararTexto');
  end else begin
    WizardForm.WelcomeLabel1.Caption := CustomMessage('Actualizar');
    WizardForm.WelcomeLabel2.Caption := FmtMessage(CustomMessage('ActualizarTexto'), [Installed, '{#Version}']);
  end;
  WizardForm.WelcomeLabel2.Caption := WizardForm.WelcomeLabel2.Caption + CustomMessage('Conserva');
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
    SuppressibleMsgBox(CustomMessage('SinInicio'), mbError, MB_OK, IDOK);
end;
