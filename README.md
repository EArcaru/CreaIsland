# CreaIsland

Dynamic Island nativa para Windows 11 hecha en **PowerShell + WPF + WinRT**, sin dependencias externas.

## Características
- **Reproductor multimedia dinámico**: Detecta sesiones activas (Spotify, YouTube Music, Edge, Chrome, etc.), muestra carátula, título, artista y controles rápidos. Se oculta automáticamente cuando no hay nada reproduciendo.
- **Telemetría del sistema**: Muestra uso de CPU, RAM y GPU en tiempo real tanto en la vista compacta como en el panel expandible al pasar el cursor.
- **Cuotas de IA**: Indicadores de uso/cuota para Gemini (Antigravity / Gemini CLI) y Claude (Claude Code / Desktop) cuando están activos.
- **Dispositivos Bluetooth**: Muestra la batería de dispositivos conectados.
- **Smart Auto-Hide y bandeja del sistema**: Se oculta automáticamente ante ventanas en pantalla completa y ofrece controles desde el icono de la bandeja del sistema (escala, centrar arriba, TopMost).

## Requisitos
- Windows 10 / Windows 11
- PowerShell 5.1 (incluido en Windows)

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
2. Ejecuta `Instalar.bat` (no requiere permisos de administrador).
   - Copiará los archivos a `%LOCALAPPDATA%\CreaIsland`.
   - Creará un acceso directo en el inicio automático de Windows (`shell:startup`).
   - Iniciará CreaIsland en segundo plano sin ventana de consola.

## Desinstalación
Ejecuta `Desinstalar.bat` para cerrar la instancia activa, eliminar el acceso directo de inicio automático y borrar la carpeta `%LOCALAPPDATA%\CreaIsland`.
