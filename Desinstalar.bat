@echo off
setlocal
chcp 65001 >nul
title Desinstalador CreaIsland (Dynamic Island)

set "DEST=%LOCALAPPDATA%\CreaIsland"
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "LNK=%STARTUP%\CreaIsland.lnk"
set "TASK_NAME=CustomAIMonitorDynamicIsland"

echo ==================================================
echo   Desinstalando CreaIsland...
echo ==================================================
echo.

:: Cerrar cualquier instancia activa
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -like '*-File*ai_monitor.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1
ping 127.0.0.1 -n 2 >nul

schtasks /Delete /TN "%TASK_NAME%" /F >nul 2>&1
if exist "%LNK%" del /F /Q "%LNK%" >nul 2>&1
if exist "%DEST%\launch_hidden.vbs" del /F /Q "%DEST%\launch_hidden.vbs" >nul 2>&1
if exist "%DEST%" rmdir /S /Q "%DEST%" >nul 2>&1

echo [OK] CreaIsland fue desinstalado por completo.
echo.
pause
