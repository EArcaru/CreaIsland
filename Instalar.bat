@echo off
setlocal EnableExtensions
chcp 65001 >nul
title Instalador CreaIsland (Dynamic Island)
set "NO_PAUSE=0"
set "PS_ARGS="
for %%A in (%*) do (
    if /I "%%~A"=="--nopause" set "NO_PAUSE=1"
    if /I "%%~A"=="--no-elevate" set "PS_ARGS=-NoElevate"
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\instalar.ps1" %PS_ARGS%
set "RC=%errorlevel%"
if "%NO_PAUSE%"=="0" pause
exit /b %RC%
