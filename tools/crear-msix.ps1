#requires -Version 5.1
# Crea salida\CreaIsland.msix, el paquete para Microsoft Store. Requiere Windows, .NET 8 y el SDK de Windows.
# Sale sin firmar: lo firma la Store. Los datos de tienda\identidad.json salen de Partner Center.
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Out  = Join-Path $Root 'salida'
$Dir  = Join-Path $Out 'msix'
$Bin  = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\makeappx.exe" | Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1
if (-not $Bin) { throw 'Falta el SDK de Windows (makeappx.exe).' }
$Bin = $Bin.DirectoryName

& dotnet build (Join-Path $Root 'src\CreaIsland.csproj') -c Release -o (Join-Path $Out 'app')
if ($LASTEXITCODE -ne 0) { throw 'La compilacion fallo.' }

if (Test-Path $Dir) { Remove-Item $Dir -Recurse -Force }
New-Item "$Dir\imagenes" -ItemType Directory | Out-Null
Copy-Item "$Out\app\CreaIsland.exe", "$Root\LICENSE" $Dir
Copy-Item "$Root\tienda\imagenes\*.png" "$Dir\imagenes"

$id = Get-Content "$Root\tienda\identidad.json" -Raw -Encoding UTF8 | ConvertFrom-Json
$v = (Get-Item "$Dir\CreaIsland.exe").VersionInfo.FileVersion
$xml = [IO.File]::ReadAllText("$Root\tienda\AppxManifest.xml")
$esc = { param($t) [Security.SecurityElement]::Escape($t) }
$xml = $xml.Replace('{NOMBRE}', (& $esc $id.nombre)).Replace('{EDITOR}', (& $esc $id.editor)).Replace('{AUTOR}', (& $esc $id.autor)).Replace('{VERSION}', $v)
[IO.File]::WriteAllText("$Dir\AppxManifest.xml", $xml)

# resources.pri: elige el tamaño de icono segun la pantalla
& "$Bin\makepri.exe" createconfig /cf "$Out\priconfig.xml" /dq en-US /o | Out-Null
& "$Bin\makepri.exe" new /pr $Dir /cf "$Out\priconfig.xml" /mn "$Dir\AppxManifest.xml" /of "$Dir\resources.pri" /o | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'makepri fallo.' }
& "$Bin\makeappx.exe" pack /d $Dir /p "$Out\CreaIsland.msix" /o
if ($LASTEXITCODE -ne 0) { throw 'makeappx fallo.' }
Write-Host "[OK] $Out\CreaIsland.msix ($v)"
