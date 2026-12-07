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
