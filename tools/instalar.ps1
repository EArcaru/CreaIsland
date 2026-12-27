#requires -Version 5.1
# Instala CreaIsland. Con administrador va a Archivos de programa (solo un administrador puede
# modificarla, porque arranca elevada para leer sensores). Sin administrador, a la carpeta del usuario.
param(
    [switch]$NoElevate,
    [switch]$Elevated,
    [string]$UserSid = '',
    [switch]$Setup, # lo llama CreaIsland-Setup.exe, que ya copio los archivos
    [switch]$PawnIO
)
$ErrorActionPreference = 'Stop'
$TaskName = 'CustomAIMonitorDynamicIsland'
$Root     = Split-Path -Parent $PSScriptRoot
$Exe      = Join-Path $Root 'app\CreaIsland.exe'
$UserDest = Join-Path $env:LOCALAPPDATA 'Programs\CreaIsland'
$Shortcut = Join-Path ([Environment]::GetFolderPath('Startup')) 'CreaIsland.lnk'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$isAdmin  = (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $UserSid) { $UserSid = $identity.User.Value }

function Stop-CreaIsland {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='CreaIsland.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and ($_.Name -eq 'CreaIsland.exe' -or $_.CommandLine -like '*-File*ai_monitor.ps1*') } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 800
}

function Copy-App([string]$Dest) {
    New-Item -ItemType Directory -Path (Join-Path $Dest 'libs') -Force | Out-Null
    Copy-Item -Path $Exe -Destination $Dest -Force
    Copy-Item -Path (Join-Path $Root 'creaisland.ico') -Destination $Dest -Force
    Copy-Item -Path (Join-Path $Root 'libs\*.dll') -Destination (Join-Path $Dest 'libs') -Force
    Get-ChildItem -Path $Dest -Recurse -File | Unblock-File
}

function Install-PawnIO {
    if (-not (Get-Service -Name 'PawnIO' -ErrorAction SilentlyContinue)) {
        if (Get-Command winget -ErrorAction SilentlyContinue) {
            Write-Host 'Instalando driver firmado PawnIO (temperatura de CPU)...'
            & winget install --id namazso.PawnIO --exact --silent --accept-package-agreements --accept-source-agreements | Out-Null
            if ($LASTEXITCODE -eq 0) { Write-Host '[OK] PawnIO instalado.' } else { Write-Host '[INFO] PawnIO no se pudo instalar (opcional).' }
        } else { Write-Host '[INFO] winget no disponible: PawnIO queda sin instalar (opcional).' }
    }
}

function Register-App([string]$dest) {
    # La tarea es del usuario que inicio la instalacion, aunque el UAC lo aceptara otra cuenta.
    $user = (New-Object Security.Principal.SecurityIdentifier($UserSid)).Translate([Security.Principal.NTAccount]).Value
    $task = @{
        TaskName  = $TaskName
        Action    = New-ScheduledTaskAction -Execute (Join-Path $dest 'CreaIsland.exe') -WorkingDirectory $dest
        Trigger   = New-ScheduledTaskTrigger -AtLogOn -User $user
        Principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        # Sin estos ajustes Windows no la inicia con bateria, la cierra al desenchufar y la corta a los 3 dias.
        Settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    }
    Register-ScheduledTask @task -Force | Out-Null
    Start-ScheduledTask -TaskName $TaskName
    Write-Host "[OK] Instalado en $dest (inicio automatico para $user)."
}

function Install-Elevated {
    Stop-CreaIsland
    $dest = Join-Path $env:ProgramFiles 'CreaIsland'
    Copy-App $dest
    Install-PawnIO
    Register-App $dest
}

# Quien usa el escritorio, aunque el UAC lo aceptara otra cuenta.
function Get-DesktopUserSid {
    $session = (Get-Process -Id $PID).SessionId
    $shell = Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$session" | Select-Object -First 1
    if ($shell) { $sid = (Invoke-CimMethod -InputObject $shell -MethodName GetOwnerSid).Sid }
    if ($sid) { $sid } else { $identity.User.Value }
}

function Install-User {
    Stop-CreaIsland
    if (Get-Process -Name 'CreaIsland' -ErrorAction SilentlyContinue) {
        throw 'CreaIsland esta abierta como administrador. Cierrala desde la bandeja del sistema y repite.'
    }
    Copy-App $UserDest
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($Shortcut)
    $link.TargetPath = Join-Path $UserDest 'CreaIsland.exe'
    $link.WorkingDirectory = $UserDest
    $link.Save()
    Start-Process -FilePath $link.TargetPath -WorkingDirectory $UserDest
    Write-Host "[OK] Instalado en $UserDest, sin administrador (sin temperatura de CPU ni FPS por ETW)."
}

# Restos de la version PowerShell. Lo hace el proceso del propio usuario; config.json se conserva.
function Remove-Legacy {
    $old = Join-Path $env:LOCALAPPDATA 'CreaIsland'
    foreach ($f in 'ai_monitor.ps1', 'launch_hidden.vbs', 'creaisland.ico') { Remove-Item -Path (Join-Path $old $f) -Force -ErrorAction SilentlyContinue }
    $oldLibs = Join-Path $old 'libs'
    if (Test-Path $oldLibs) {
        Get-ChildItem (Join-Path $Root 'libs') -Filter *.dll | ForEach-Object { Remove-Item (Join-Path $oldLibs $_.Name) -Force -ErrorAction SilentlyContinue }
        if (-not (Get-ChildItem $oldLibs -Force)) { Remove-Item $oldLibs -Force -ErrorAction SilentlyContinue }
    }
}

try {
    if ($Setup) {
        Stop-CreaIsland
        if ($PawnIO) { Install-PawnIO }
        $UserSid = Get-DesktopUserSid
        Register-App $Root
        Remove-Item -Path $Shortcut -Force -ErrorAction SilentlyContinue
        if (Test-Path (Join-Path $UserDest 'CreaIsland.exe')) { Remove-Item -Path $UserDest -Recurse -Force -ErrorAction SilentlyContinue }
        Remove-Legacy
        exit 0
    }
    if (-not (Test-Path $Exe)) { throw "No se encontro $Exe. Descarga el repositorio completo o ejecuta Compilar.bat." }

    if ($isAdmin) {
        Install-Elevated
        if ($Elevated) { exit 0 } # la limpieza la hace el proceso que pidio el UAC
        $asAdmin = $true
    } else {
        $asAdmin = $false
        if (-not $NoElevate) {
            Write-Host 'Solicitando permisos de administrador (temperatura de CPU y FPS)...'
            try {
                $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Elevated -UserSid $UserSid"
            } catch {
                $p = $null
                Write-Host '[INFO] Permiso cancelado. Continuando sin administrador...'
            }
            if ($p) {
                if ($p.ExitCode -ne 0) { throw 'La instalacion como administrador fallo.' }
                $asAdmin = $true
                Write-Host '[OK] CreaIsland instalada en Archivos de programa e iniciada.'
            }
        }
        if (-not $asAdmin) { Install-User }
    }

    if ($asAdmin) {
        # Evita un segundo arranque desde una instalacion anterior sin administrador.
        Remove-Item -Path $Shortcut -Force -ErrorAction SilentlyContinue
        if (Test-Path (Join-Path $UserDest 'CreaIsland.exe')) { Remove-Item -Path $UserDest -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Remove-Legacy
    exit 0
} catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    if ($Elevated) { Start-Sleep -Seconds 8 } # la ventana elevada se cierra sola
    exit 1
}
