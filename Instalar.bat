@echo off
setlocal EnableExtensions
chcp 65001 >nul
title Instalador CreaIsland (Dynamic Island)

set "NO_PAUSE=0"
set "SKIP_ELEV=0"
for %%A in (%*) do (
    if /I "%%~A"=="--nopause" set "NO_PAUSE=1"
    if /I "%%~A"=="--no-elevate" set "SKIP_ELEV=1"
    if /I "%%~A"=="--elevated" set "SKIP_ELEV=1"
)

:: 1) Auto-elevacion inteligente con respaldo sin permisos si se cancela UAC
set "IS_ADMIN=0"
net session >nul 2>&1
if %errorlevel%==0 set "IS_ADMIN=1"

if "%IS_ADMIN%"=="0" if "%SKIP_ELEV%"=="0" (
    echo Solicitando permisos de Administrador para habilitar lectura de temperatura de CPU...
    if "%NO_PAUSE%"=="1" (
        powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath '%~f0' -ArgumentList '--elevated','--nopause' -Verb RunAs -Wait -ErrorAction Stop; exit 0 } catch { exit 1 }" >nul 2>&1
    ) else (
        powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath '%~f0' -ArgumentList '--elevated' -Verb RunAs -ErrorAction Stop; exit 0 } catch { exit 1 }" >nul 2>&1
    )
    if not errorlevel 1 exit /b 0
    echo [INFO] Elevacion UAC cancelada. Continuando en modo usuario normal ^(sin temperatura de CPU^)...
    echo.
)

:: Re-verificar nivel de privilegio real
set "RL=LIMITED"
net session >nul 2>&1
if %errorlevel%==0 set "RL=HIGHEST"

set "SRC=%~dp0"
set "DEST=%LOCALAPPDATA%\CreaIsland"
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "LNK=%STARTUP%\CreaIsland.lnk"
set "TASK_NAME=CustomAIMonitorDynamicIsland"

echo ==================================================
echo   Instalando CreaIsland en %DEST%
echo   Modo de privilegios: %RL%
echo ==================================================
echo.

:: Cerrar instancia previa si existe
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*-File*ai_monitor.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1
ping 127.0.0.1 -n 2 >nul

if not exist "%DEST%" mkdir "%DEST%"
copy /Y "%SRC%ai_monitor.ps1" "%DEST%\ai_monitor.ps1" >nul
if exist "%DEST%\launch_hidden.vbs" del /F /Q "%DEST%\launch_hidden.vbs" >nul 2>&1
if exist "%SRC%creaisland.ico" copy /Y "%SRC%creaisland.ico" "%DEST%\creaisland.ico" >nul
if exist "%SRC%libs" (
    if not exist "%DEST%\libs" mkdir "%DEST%\libs"
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Copy-Item -Path '%SRC%libs\*' -Destination '%DEST%\libs\' -Recurse -Force -ErrorAction SilentlyContinue; Get-ChildItem -Path '%DEST%\libs' -Filter '*.dll' -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue" >nul 2>&1
)

:: Si corre elevado, asegurar driver firmado PawnIO (requerido por LibreHardwareMonitor 0.9.6 en Windows 11 con HVCI)
if "%RL%"=="HIGHEST" (
    sc query PawnIO >nul 2>&1
    if errorlevel 1 (
        echo Instalando driver firmado PawnIO ^(lectura segura de temperatura de CPU en Windows 11^)...
        winget install --id namazso.PawnIO --exact --silent --accept-package-agreements --accept-source-agreements >nul 2>&1
        if not errorlevel 1 (
            echo [OK] Driver PawnIO instalado correctamente.
        ) else (
            echo [INFO] No se pudo instalar PawnIO automaticamente via winget ^(opcional^).
        )
    )
)

:: Eliminar acceso directo antiguo en shell:startup para evitar doble arranque
if exist "%LNK%" del /F /Q "%LNK%" >nul 2>&1

:: Registrar tarea programada de inicio automatico con /RL HIGHEST (si hubo UAC) o /RL LIMITED (respaldo)
:: Ejecuta powershell.exe directamente (sin wscript.exe ni launch_hidden.vbs para evitar falsos positivos de Defender)
schtasks /Create /TN "%TASK_NAME%" /TR "powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File \"%DEST%\ai_monitor.ps1\"" /SC ONLOGON /RL %RL% /F >nul 2>&1
if %errorlevel%==0 (
    echo [OK] Tarea programada "%TASK_NAME%" registrada ^(/RL %RL%^).
    schtasks /Run /TN "%TASK_NAME%" >nul 2>&1
    if %errorlevel% NEQ 0 powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile','-NonInteractive','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File','%DEST%\ai_monitor.ps1' -WindowStyle Hidden" >nul 2>&1
) else (
    echo [AVISO] No se pudo registrar la tarea programada; usando inicio en shell:startup...
    powershell -NoProfile -ExecutionPolicy Bypass -Command "$ws = New-Object -ComObject WScript.Shell; $s = $ws.CreateShortcut('%LNK%'); $s.TargetPath = 'powershell.exe'; $s.Arguments = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File \"%DEST%\ai_monitor.ps1\"'; $s.WorkingDirectory = '%DEST%'; $s.WindowStyle = 7; if (Test-Path '%DEST%\creaisland.ico') { $s.IconLocation = '%DEST%\creaisland.ico,0' }; $s.Description = 'CreaIsland Dynamic Island'; $s.Save()"
    powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath 'powershell.exe' -ArgumentList '-NoProfile','-NonInteractive','-WindowStyle','Hidden','-ExecutionPolicy','Bypass','-File','%DEST%\ai_monitor.ps1' -WindowStyle Hidden" >nul 2>&1
)

echo.
echo [OK] CreaIsland instalado e iniciado correctamente.
echo      - Carpeta: %DEST%
echo      - Tarea programada: %TASK_NAME% ^(%RL%^)
echo.
if "%NO_PAUSE%"=="0" pause
