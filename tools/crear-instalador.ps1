#requires -Version 5.1
# Compila la app y crea salida\CreaIsland-Setup.exe. Requiere Windows y el SDK de .NET 8 o superior.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Root = Split-Path -Parent $PSScriptRoot
$Out  = Join-Path $Root 'salida'
$Inno = Join-Path $Out 'inno'
$Hash = 'f780898e402ff80612cc8d9fcb8c6e02932bd1cb4c900ffdaa31f9341cfb49f4'

& dotnet build (Join-Path $Root 'src\CreaIsland.csproj') -c Release -o (Join-Path $Out 'app')
if ($LASTEXITCODE -ne 0) { throw 'La compilacion fallo.' }

if (-not (Test-Path "$Inno\tools\ISCC.exe")) {
    $zip = Join-Path $Out 'inno.zip'
    Invoke-WebRequest 'https://api.nuget.org/v3-flatcontainer/tools.innosetup/6.7.3/tools.innosetup.6.7.3.nupkg' -OutFile $zip -UseBasicParsing
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $Hash) { throw 'La descarga de Inno Setup no coincide con el hash esperado.' }
    Expand-Archive -Path $zip -DestinationPath $Inno -Force
}
& "$Inno\tools\ISCC.exe" /Qp "/DExe=$Out\app\CreaIsland.exe" "/O$Out" (Join-Path $Root 'instalador\CreaIsland.iss')
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup fallo.' }

$setup = Join-Path $Out 'CreaIsland-Setup.exe'
"$((Get-FileHash $setup -Algorithm SHA256).Hash.ToLower())  CreaIsland-Setup.exe" | Set-Content "$setup.sha256" -Encoding ascii
Write-Host "[OK] $setup"
