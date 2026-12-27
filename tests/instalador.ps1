# Instala, actualiza y desinstala de verdad. Solo para GitHub Actions: cambia el equipo donde se ejecuta.
param([Parameter(Mandatory)][string]$Setup)
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { throw 'Esta prueba solo se ejecuta en GitHub Actions.' }
$app    = Join-Path $env:ProgramFiles 'CreaIsland'
$data   = Join-Path $env:LOCALAPPDATA 'CreaIsland'
$task   = 'CustomAIMonitorDynamicIsland'
$config = Join-Path $data 'config.json'
$script:bad = 0

function Check([string]$name, [bool]$ok) {
    if ($ok) { Write-Host "OK    $name" } else { Write-Host "::error::FALLA $name"; $script:bad++ }
}
function Run([string]$file, [string]$arguments) {
    $p = Start-Process -FilePath $file -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART $arguments" -PassThru
    $null = $p.Handle # sin esto, Windows PowerShell pierde el codigo de salida
    if (-not $p.WaitForExit(120000)) { throw "$file no termino" }
    Check "$(Split-Path $file -Leaf) $arguments termina bien (codigo $($p.ExitCode))" ($p.ExitCode -eq 0)
}
function Wait-For([scriptblock]$condition, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i++) { if (& $condition) { return $true }; Start-Sleep -Seconds 1 }
    return [bool](& $condition)
}

Run $Setup '/TASKS="" /LOG=salida\instalar.log'
Check 'Copia la app' (Test-Path "$app\CreaIsland.exe")
Check 'Copia las librerias' ((Get-ChildItem "$app\libs\*.dll").Count -eq (Get-ChildItem 'libs\*.dll').Count)
$t = Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
Check 'Crea la tarea elevada' ($t -and $t.Principal.RunLevel -eq 'Highest')
Check 'La tarea no se corta con bateria ni por tiempo' ($t -and -not $t.Settings.DisallowStartIfOnBatteries -and -not $t.Settings.StopIfGoingOnBatteries -and $t.Settings.ExecutionTimeLimit -eq 'PT0S')
Check 'La isla queda abierta' (Wait-For { Get-Process CreaIsland -ErrorAction SilentlyContinue } 20)
Check 'Caratulas desactivadas al instalar' ((Get-Content $config -Raw) -match '"OnlineArt":false')

Run $Setup '/LOG=salida\actualizar.log /MERGETASKS="!pawnio"'
Check 'Actualizar respeta las caratulas desactivadas' ((Get-Content $config -Raw) -match '"OnlineArt":false')
Check 'La isla vuelve a abrirse' (Wait-For { Get-Process CreaIsland -ErrorAction SilentlyContinue } 20)
Start-Sleep -Seconds 8
Check 'Sigue abierta y sin errores graves' ((Get-Process CreaIsland -ErrorAction SilentlyContinue) -and -not (Test-Path "$data\last_error.log"))
Get-Content "$data\startup.log" -ErrorAction SilentlyContinue

Run "$app\unins000.exe" ''
Check 'Quita los archivos' (Wait-For { -not (Test-Path $app) } 20)
Check 'Quita la tarea' (-not (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue))
Check 'Cierra la isla' (-not (Get-Process CreaIsland -ErrorAction SilentlyContinue))
Check 'Quita preferencias y registros' (-not (Test-Path $data))
if ($script:bad) { exit 1 }
