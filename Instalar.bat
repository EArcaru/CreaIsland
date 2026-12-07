@echo off
setlocal
chcp 65001 >nul
title Instalador CreaIsland (Dynamic Island)

set "SRC=%~dp0"
set "DEST=%LOCALAPPDATA%\CreaIsland"
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "LNK=%STARTUP%\CreaIsland.lnk"

echo ==================================================
echo   Instalando CreaIsland en %DEST%
echo ==================================================
echo.

:: Cerrar instancia previa si existe
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*ai_monitor.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1

if not exist "%DEST%" mkdir "%DEST%"
copy /Y "%SRC%ai_monitor.ps1" "%DEST%\ai_monitor.ps1" >nul
copy /Y "%SRC%launch_hidden.vbs" "%DEST%\launch_hidden.vbs" >nul
if exist "%SRC%creaisland.ico" copy /Y "%SRC%creaisland.ico" "%DEST%\creaisland.ico" >nul

:: Crear acceso directo de inicio automatico en shell:startup (sin permisos de administrador)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$ws = New-Object -ComObject WScript.Shell; $s = $ws.CreateShortcut('%LNK%'); $s.TargetPath = 'wscript.exe'; $s.Arguments = '\"%DEST%\launch_hidden.vbs\"'; $s.WorkingDirectory = '%DEST%'; if (Test-Path '%DEST%\creaisland.ico') { $s.IconLocation = '%DEST%\creaisland.ico,0' }; $s.Description = 'CreaIsland Dynamic Island'; $s.Save()"

:: Lanzar CreaIsland inmediatamente sin consola
start "" wscript.exe "%DEST%\launch_hidden.vbs"

echo.
echo [OK] CreaIsland instalado e iniciado correctamente.
echo      - Carpeta: %DEST%
echo      - Inicio automatico: %LNK%
echo.
pause
