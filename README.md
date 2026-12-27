# CreaIsland

Dynamic Island nativa para Windows 11 hecha en **C# + WPF + WinRT** sobre .NET Framework 4.8, que ya viene con Windows: no hay que instalar ningún runtime.

## Características
- **Reproductor multimedia dinámico**: Detecta sesiones activas (Spotify, YouTube Music, Edge, Chrome, etc.), muestra carátula, título, artista y controles rápidos. Se oculta automáticamente cuando no hay nada reproduciendo.
- **Telemetría del sistema y FPS**: Muestra uso de CPU, RAM y GPU en tiempo real (estabilizado por motores de carga y suavizado EMA), temperaturas, velocidad de red y un **contador automático de FPS pasivo** (ETW nativo DXGI/D3D9 con timestamps QPC y suavizado EMA, sin inyección de DLLs) que aparece únicamente cuando hay un juego real en ejecución, excluyendo launchers, overlays y navegadores.
- **Cuotas de IA**: Indicadores de uso/cuota para Gemini (Antigravity / Gemini CLI) y Claude (Claude Code / Desktop) cuando están activos.
- **Dispositivos Bluetooth**: Muestra la batería de dispositivos conectados.
- **Smart Auto-Hide, modo Fijo y bandeja del sistema**: Oculta la isla de `Alt + Tab` / `Win + Tab`, la esconde por completo mientras haya un juego o aplicación a pantalla completa en su monitor, aunque el foco esté en otro monitor (no reacciona al mouse ni toma el foco) y ofrece la opción **"Siempre visible (Fijo)"**, escala y controles desde el menú clic derecho y la bandeja del sistema.

## Requisitos
- Windows 10 (1903 o posterior) / Windows 11

## Temperatura de CPU (opcional)
CreaIsland intenta leer la temperatura del CPU automáticamente en 3 niveles sin mostrar errores si no hay sensor accesible:
1. **Monitor abierto en segundo plano (sin permisos de administrador en CreaIsland):** Si tienes [LibreHardwareMonitor](https://github.com/LibreHardwareMonitor/LibreHardwareMonitor), OpenHardwareMonitor o HWiNFO (con WMI activo) ejecutándose en segundo plano, CreaIsland leerá automáticamente la temperatura desde WMI.
2. **Librería portable incluida (`libs\LibreHardwareMonitorLib.dll`) + driver firmado PawnIO:** Al ejecutar `Instalar.bat` y aceptar el UAC, CreaIsland instala automáticamente el driver firmado por Microsoft (`namazso.PawnIO`, compatible con Integridad de Memoria / HVCI en Windows 11) y registra la tarea con `/RL HIGHEST` para leer directamente el sensor del CPU (`Core (Tctl/Tdie)` / `CPU Package`).
3. **Sensor nativo de Windows:** En laptops o placas compatibles, consulta automáticamente las zonas térmicas nativas de Windows (`MSAcpi_ThermalZoneTemperature` / `Thermal Zone Information`).

Si el equipo no expone ningún sensor de CPU, CreaIsland oculta silenciosamente el dato de CPU y muestra únicamente GPU y velocidad de red.

## Instalación
1. Descarga o clona este repositorio:
   ```bat
   git clone https://github.com/EArcaru/CreaIsland.git
   ```
2. Ejecuta `Instalar.bat` (auto-elevación UAC opcional para temperatura de CPU y ETW; cuenta con respaldo en modo usuario normal).
   - **Con administrador:** instala en `C:\Program Files\CreaIsland` y registra la tarea `CustomAIMonitorDynamicIsland`, que la inicia con tu sesión. La app arranca elevada para leer sensores, por eso vive en una carpeta que solo un administrador puede modificar.
   - **Sin administrador:** instala en `%LOCALAPPDATA%\Programs\CreaIsland` con un acceso directo de inicio (sin temperatura de CPU por driver ni FPS por ETW).
   - Si tenías la versión PowerShell, la reemplaza y conserva tus preferencias.

Las preferencias y los registros (`startup.log`, `last_error.log`) están en `%LOCALAPPDATA%\CreaIsland`.

## Privacidad
- Los tokens de Gemini y Claude solo se leen del equipo y se envían a su propio servicio para consultar la cuota.
- El uso de Claude en vivo necesita iniciar sesión una vez en Claude Code (bandeja: **Conectar uso de Claude en vivo**). Es opcional: sin Claude abierto, su tarjeta no aparece. La isla pregunta el uso con `claude -p "/usage"`, que no gasta cuota, y solo si eso no da el dato lo consulta directamente con esa sesión. Siempre se ejecuta sin permisos de administrador.
- Si una canción no trae carátula, se busca por artista y título en iTunes. Solo se hace con apps de música, nunca con videos del navegador, y se puede desactivar en la bandeja: **Caratulas de internet**.

## Desarrollo
- `src/`: código de la app. `src/UI/Island.xaml` es la interfaz.
- `Compilar.bat`: compila y actualiza `app\CreaIsland.exe` (requiere el SDK de .NET 8 o posterior).
- `dotnet run --project tests`: ejecuta las comprobaciones en Windows (abre unas ventanas de prueba unos segundos).

## Desinstalación
Ejecuta `Desinstalar.bat`. Pide administrador si hace falta, quita la tarea, los archivos y las preferencias, y avisa si algo no se pudo borrar. El driver PawnIO se conserva porque otras apps pueden usarlo.
