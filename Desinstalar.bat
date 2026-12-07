@echo off
setlocal
chcp 65001 >nul
title Desinstalador CreaIsland (Dynamic Island)

set "DEST=%LOCALAPPDATA%\CreaIsland"
set "STARTUP=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup"
set "LNK=%STARTUP%\CreaIsland.lnk"

echo ==================================================
echo   Desinstalando CreaIsland...
echo ==================================================
echo.

:: Cerrar cualquier instancia activa
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-CimInstance Win32_Process -Filter \"Name='powershell.exe'\" | Where-Object { $_.CommandLine -like '*ai_monitor.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }" >nul 2>&1
timeout /t 1 /nobreak >nul

if exist "%LNK%" del /F /Q "%LNK%" >nul 2>&1
if exist "%DEST%" rmdir /S /Q "%DEST%" >nul 2>&1

echo [OK] CreaIsland fue desinstalado por completo.
echo.
pause
