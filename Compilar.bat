@echo off
:: Compila src y deja el resultado en app\CreaIsland.exe. Requiere el SDK de .NET 8 o superior.
setlocal
dotnet build "%~dp0src\CreaIsland.csproj" -c Release -o "%~dp0src\bin\salida" || (pause & exit /b 1)
copy /Y "%~dp0src\bin\salida\CreaIsland.exe" "%~dp0app\CreaIsland.exe" >nul || (pause & exit /b 1)
echo [OK] app\CreaIsland.exe actualizado. Ejecuta Instalar.bat para instalarlo.
pause
