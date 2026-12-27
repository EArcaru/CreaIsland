@echo off
setlocal
chcp 65001 >nul
title Desinstalador CreaIsland (Dynamic Island)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\desinstalar.ps1"
set "RC=%errorlevel%"
pause
exit /b %RC%
