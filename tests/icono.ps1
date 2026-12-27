# Guarda el icono que muestra el Explorador para un archivo y falla si es el generico de Windows.
param([Parameter(Mandatory)][string]$File, [Parameter(Mandatory)][string]$Out)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -Namespace Native -Name Shell -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct Info { public IntPtr Icon; public int Index; public uint Attributes;
  [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string Type; }
[DllImport("shell32.dll", CharSet = CharSet.Unicode)]
public static extern IntPtr SHGetFileInfo(string path, uint attributes, ref Info info, int size, uint flags);
'@
function Get-Icon([string]$path, [uint32]$flags) {
    $i = New-Object Native.Shell+Info
    [void][Native.Shell]::SHGetFileInfo($path, 0x80, [ref]$i, [Runtime.InteropServices.Marshal]::SizeOf($i), (0x100 -bor $flags))
    [System.Drawing.Icon]::FromHandle($i.Icon).ToBitmap()
}
function Get-Pixels($bmp) { (0..($bmp.Height - 1) | ForEach-Object { $y = $_; 0..($bmp.Width - 1) | ForEach-Object { $bmp.GetPixel($_, $y).ToArgb() } }) -join ',' }
$full = (Resolve-Path $File).Path
foreach ($size in @{ n = 'chico'; f = 1 }, @{ n = 'grande'; f = 0 }) {
    $bmp = Get-Icon $full $size.f
    $bmp.Save((Join-Path (Resolve-Path .).Path "$Out-$($size.n).png"))
    $generic = Get-Icon 'generico.exe' ($size.f -bor 0x10) # el que usa Windows cuando un .exe no tiene icono
    if ((Get-Pixels $bmp) -eq (Get-Pixels $generic)) { throw "El Explorador muestra el icono generico ($($size.n)) en $File" }
    Write-Host "OK    Icono $($size.n) de $File"
}
