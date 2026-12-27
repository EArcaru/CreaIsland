# Instala el paquete de la Store firmado con un certificado de prueba, lo abre y comprueba que funcione. Solo para CI.
$ErrorActionPreference = 'Stop'
$Out = Join-Path (Split-Path -Parent $PSScriptRoot) 'salida'
$script:mal = 0
function Check($ok, $t) { if ($ok) { "OK    $t" } else { "FALLA $t"; $script:mal++ } }
$xml = [xml](Get-Content "$Out\msix\AppxManifest.xml")
$cert = New-SelfSignedCertificate -Type CodeSigningCert -Subject $xml.Package.Identity.Publisher -CertStoreLocation Cert:\CurrentUser\My
Export-Certificate -Cert $cert -FilePath "$Out\prueba.cer" | Out-Null
Import-Certificate -FilePath "$Out\prueba.cer" -CertStoreLocation Cert:\LocalMachine\TrustedPeople | Out-Null
Copy-Item "$Out\CreaIsland.msix" "$Out\prueba.msix" -Force
$sign = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\10.*\x64\signtool.exe" | Select-Object -Last 1
& $sign.FullName sign /fd SHA256 /sha1 $cert.Thumbprint "$Out\prueba.msix" | Out-Null
Check ($LASTEXITCODE -eq 0) 'Firma de prueba'
Add-AppxPackage "$Out\prueba.msix"
$pkg = Get-AppxPackage $xml.Package.Identity.Name
Check ($null -ne $pkg) "Se instala: $($pkg.PackageFullName)"
Start-Process "shell:AppsFolder\$($pkg.PackageFamilyName)!CreaIsland"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$b = [Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
# CaptureBlt: sin el, las ventanas con transparencia como la isla no salen
$modo = [Drawing.CopyPixelOperation]([int][Drawing.CopyPixelOperation]::SourceCopy -bor [int][Drawing.CopyPixelOperation]::CaptureBlt)
foreach ($s in 5, 20) {
    Start-Sleep $(if ($s -eq 5) { 5 } else { 15 })
    [Drawing.Graphics]::FromImage($bmp).CopyFromScreen(0, 0, 0, 0, $bmp.Size, $modo)
    $bmp.Save("$Out\msix-pantalla-$s.png")
}
$p = @(Get-Process CreaIsland -ErrorAction SilentlyContinue)
Check ($p.Count -eq 1 -and $p[0].Path -like '*WindowsApps*') "Queda abierta desde el paquete"
$data = "$env:LOCALAPPDATA\Packages\$($pkg.PackageFamilyName)\LocalCache\Local\CreaIsland"
Check (Test-Path "$data\startup.log") 'Guarda sus datos dentro del paquete'
if (Test-Path "$data\startup.log") { Copy-Item "$data\startup.log" "$Out\msix-startup.log"; Get-Content "$data\startup.log" }
if (Test-Path "$data\last_error.log") { Copy-Item "$data\last_error.log" "$Out\msix-errores.log"; Get-Content "$data\last_error.log" }
Check (-not (Test-Path "$env:LOCALAPPDATA\CreaIsland")) 'No deja nada fuera del paquete'
$p | Stop-Process -Force
Start-Sleep 1
Remove-AppxPackage $pkg.PackageFullName
Check ($null -eq (Get-AppxPackage $xml.Package.Identity.Name)) 'Se desinstala'
exit $script:mal
