#requires -Version 5.1
# Desinstala CreaIsland y comprueba que no quede nada antes de decir que termino.
param([switch]$Elevated)
$ErrorActionPreference = 'Stop'
$TaskName   = 'CustomAIMonitorDynamicIsland'
$AdminDest  = Join-Path $env:ProgramFiles 'CreaIsland'
$UserDest   = Join-Path $env:LOCALAPPDATA 'Programs\CreaIsland'
$DataDir    = Join-Path $env:LOCALAPPDATA 'CreaIsland'
$Shortcut   = Join-Path ([Environment]::GetFolderPath('Startup')) 'CreaIsland.lnk'
$isAdmin    = (New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

function Test-Task {
    # Una tarea elevada puede dar "acceso denegado" sin permisos: eso tambien significa que existe.
    try {
        $service = New-Object -ComObject Schedule.Service
        $service.Connect()
        $null = $service.GetFolder('\').GetTask($TaskName)
        return $true
    } catch {
        return $_.Exception.GetBaseException().HResult -ne 0x80070002 # no encontrada
    }
}

function Stop-CreaIsland {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe' OR Name='CreaIsland.exe'" |
        Where-Object { $_.ProcessId -ne $PID -and ($_.Name -eq 'CreaIsland.exe' -or $_.CommandLine -like '*-File*ai_monitor.ps1*') } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 800
}

function Remove-Admin {
    Stop-CreaIsland
    if (Test-Task) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false }
    # Instalada con CreaIsland-Setup.exe: su desinstalador tambien la quita de Aplicaciones instaladas.
    $setup = Join-Path $AdminDest 'unins000.exe'
    if (Test-Path $setup) {
        Start-Process -FilePath $setup -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait
        for ($i = 0; $i -lt 30 -and (Test-Path $setup); $i++) { Start-Sleep -Seconds 1 }
    }
    if (Test-Path $AdminDest) { Remove-Item -Path $AdminDest -Recurse -Force }
}

try {
    if ($isAdmin) {
        Remove-Admin
        if ($Elevated) { exit 0 }
    } elseif ((Test-Task) -or (Test-Path $AdminDest)) {
        Write-Host 'Solicitando permisos de administrador para quitar la tarea y Archivos de programa...'
        try {
            $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -PassThru -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Elevated"
        } catch { throw 'Permiso cancelado: CreaIsland sigue instalada.' }
        if ($p.ExitCode -ne 0) { throw 'No se pudo quitar la parte de administrador.' }
    }

    Stop-CreaIsland
    foreach ($path in $Shortcut, $UserDest, $DataDir) {
        if (Test-Path $path) { Remove-Item -Path $path -Recurse -Force }
    }

    $left = @($AdminDest, $UserDest, $DataDir, $Shortcut | Where-Object { Test-Path $_ })
    if (Test-Task) { $left += "tarea programada $TaskName" }
    if ($left.Count -gt 0) { throw "Quedaron restos: $($left -join ', ')" }

    Write-Host '[OK] CreaIsland fue desinstalada por completo.'
    if (Get-Service -Name 'PawnIO' -ErrorAction SilentlyContinue) {
        Write-Host '[INFO] El driver PawnIO sigue instalado porque otras apps pueden usarlo. Para quitarlo: winget uninstall namazso.PawnIO'
    }
    exit 0
} catch {
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    if ($Elevated) { Start-Sleep -Seconds 8 }
    exit 1
}
