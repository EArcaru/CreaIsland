# Instala, actualiza y desinstala de verdad. Solo para GitHub Actions: cambia el equipo donde se ejecuta.
# $Older y $Newer son el mismo instalador compilado con otra version.
param([Parameter(Mandatory)][string]$Setup, [Parameter(Mandatory)][string]$Older, [Parameter(Mandatory)][string]$Newer)
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { throw 'Esta prueba solo se ejecuta en GitHub Actions.' }
$app    = Join-Path $env:ProgramFiles 'CreaIsland'
$data   = Join-Path $env:LOCALAPPDATA 'CreaIsland'
$task   = 'CustomAIMonitorDynamicIsland'
$config = Join-Path $data 'config.json'
$desktop = Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'CreaIsland.lnk'
$script:bad = 0

function Check([string]$name, [bool]$ok) {
    if ($ok) { Write-Host "OK    $name" } else { Write-Host "::error::FALLA $name"; $script:bad++ }
}
function Get-Version([string]$file) { (Get-Item $file).VersionInfo.FileVersion }
function Run([string]$file, [string]$arguments, [int]$expected = 0) {
    $p = Start-Process -FilePath $file -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART $arguments" -PassThru
    $null = $p.Handle # sin esto, Windows PowerShell pierde el codigo de salida
    if (-not $p.WaitForExit(120000)) { throw "$file no termino" }
    Check "$(Split-Path $file -Leaf) $arguments termina con codigo $expected (dio $($p.ExitCode))" ($p.ExitCode -eq $expected)
}
function Wait-For([scriptblock]$condition, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i++) { if (& $condition) { return $true }; Start-Sleep -Seconds 1 }
    return [bool](& $condition)
}

$version = Get-Version 'salida\app\CreaIsland.exe'
Run $Older '/TASKS="" /LOG=salida\instalar.log'
Check 'Parte de una version anterior' ((Get-Version "$app\CreaIsland.exe") -eq '2.0.0.0')
Check 'Copia la app' (Test-Path "$app\CreaIsland.exe")
Check 'Sin icono de escritorio si no se pide' (-not (Test-Path $desktop))
Check 'Copia las librerias' ((Get-ChildItem "$app\libs\*.dll").Count -eq (Get-ChildItem 'libs\*.dll').Count)
$t = Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
Check 'Crea la tarea elevada' ($t -and $t.Principal.RunLevel -eq 'Highest')
Check 'La tarea no se corta con bateria ni por tiempo' ($t -and -not $t.Settings.DisallowStartIfOnBatteries -and -not $t.Settings.StopIfGoingOnBatteries -and $t.Settings.ExecutionTimeLimit -eq 'PT0S')
Check 'La isla queda abierta' (Wait-For { Get-Process CreaIsland -ErrorAction SilentlyContinue } 20)
Check 'Caratulas desactivadas al instalar' ((Get-Content $config -Raw) -match '"OnlineArt":false')

Run $Setup '/LOG=salida\actualizar.log /MERGETASKS="!pawnio,escritorio"'
Check "Actualiza a la $version" ((Get-Version "$app\CreaIsland.exe") -eq $version)
Check 'Crea el icono del escritorio si se pide' (Test-Path $desktop)
Check 'Actualizar respeta las caratulas desactivadas' ((Get-Content $config -Raw) -match '"OnlineArt":false')
Get-Process CreaIsland -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 3 # la tarea tarda un momento en darse por terminada
Invoke-Item $desktop
Check 'El icono del escritorio abre la isla' (Wait-For { Get-Process CreaIsland -ErrorAction SilentlyContinue } 20)
Start-Sleep -Seconds 8
Check 'Sigue abierta y sin errores graves' ((Get-Process CreaIsland -ErrorAction SilentlyContinue) -and -not (Test-Path "$data\last_error.log"))
Get-Content "$data\startup.log" -ErrorAction SilentlyContinue

Run $Setup '/MERGETASKS="!pawnio"'
Check 'Reparar la misma version la deja abierta' (Wait-For { Get-Process CreaIsland -ErrorAction SilentlyContinue } 20)
Run $Newer '/MERGETASKS="!pawnio"'
Run $Setup '' 1
Check 'No reemplaza una version mas nueva' ((Get-Version "$app\CreaIsland.exe") -eq '99.0.0.0')
Check 'Y la deja abierta' ([bool](Get-Process CreaIsland -ErrorAction SilentlyContinue))

Run "$app\unins000.exe" ''
Check 'Quita los archivos' (Wait-For { -not (Test-Path $app) } 20)
Check 'Quita el icono del escritorio' (-not (Test-Path $desktop))
Check 'Quita la tarea' (-not (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue))
Check 'Cierra la isla' (-not (Get-Process CreaIsland -ErrorAction SilentlyContinue))
Check 'Quita preferencias y registros' (-not (Test-Path $data))
if ($script:bad) { exit 1 }
