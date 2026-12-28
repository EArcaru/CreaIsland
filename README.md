# CreaIsland

[English](README.en.md)

Dynamic Island nativa para Windows 11 hecha en **C# + WPF + WinRT** sobre .NET Framework 4.8, que ya viene con Windows: no hay que instalar ningún runtime.

## Características
- **Reproductor multimedia dinámico**: Detecta sesiones activas (Spotify, YouTube Music, Edge, Chrome, etc.), muestra carátula, título, artista y controles rápidos. Se oculta automáticamente cuando no hay nada reproduciendo.
- **Telemetría del sistema y FPS**: Muestra uso de CPU, RAM y GPU en tiempo real (estabilizado por motores de carga y suavizado EMA), temperaturas, velocidad de red y un **contador automático de FPS pasivo** (ETW nativo DXGI/D3D9 con timestamps QPC y suavizado EMA, sin inyección de DLLs) que aparece únicamente cuando hay un juego real en ejecución, excluyendo launchers, overlays y navegadores.
- **Cuotas de IA**: Indicadores de uso/cuota para Gemini (Antigravity) y Claude (Claude Code / Desktop) cuando están activos.
- **Español e inglés**: usa el idioma de Windows (inglés si no está en español).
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
Es gratis de las dos formas. Instala solo una: no se abren las dos a la vez.

| | [Microsoft Store](https://apps.microsoft.com/detail/9NM43ZCK0LF1) | [GitHub](https://github.com/EArcaru/CreaIsland/releases/latest) |
|---|---|---|
| Instalación | Un clic, sin aviso azul ni administrador | `CreaIsland-Setup.exe`, como administrador |
| Actualizaciones | Automáticas | A mano |
| FPS en juegos | Con un permiso de Windows, una sola vez | Sí |
| Temperatura de CPU | Solo si la PC la ofrece o con LibreHardwareMonitor abierto | Completa, con el driver PawnIO |

**Desde GitHub:** descarga `CreaIsland-Setup.exe` de [Releases](https://github.com/EArcaru/CreaIsland/releases), ábrelo y sigue los pasos. Necesita permisos de administrador: la app se abre elevada para leer sensores, y por eso se instala en `C:\Program Files\CreaIsland`, que solo un administrador puede modificar.

Queda configurada para abrirse sola al iniciar sesión en Windows.

Mientras no esté firmado, Windows puede mostrar un aviso azul de SmartScreen: **Más información → Ejecutar de todas formas**. Cada versión publica el SHA-256 del instalador para comprobar la descarga.

**Desde el código:** clona el repositorio y ejecuta `Instalar.bat`. Si no aceptas el permiso de administrador, se instala en `%LOCALAPPDATA%\Programs\CreaIsland`, sin temperatura de CPU por driver ni FPS.

Ambas opciones reemplazan la versión anterior y conservan tus preferencias.

Las preferencias y los registros (`startup.log`, `last_error.log`) están en `%LOCALAPPDATA%\CreaIsland`.

## Privacidad
Política completa: [PRIVACIDAD.txt](PRIVACIDAD.txt). En resumen:
- No lee ni envía tus sesiones de Claude o Google. El uso de Gemini se pide a Antigravity dentro de tu equipo.
- El uso de Claude en vivo necesita iniciar sesión una vez en Claude Code (bandeja: **Conectar uso de Claude en vivo**). Es opcional: sin Claude abierto, su tarjeta no aparece. La isla pregunta el uso con `claude -p "/usage"`, que no gasta cuota. Siempre se ejecuta sin permisos de administrador.
- Si una canción no trae carátula, se busca por artista y título en iTunes. Solo se hace con apps de música, nunca con videos del navegador, y se puede desactivar en la bandeja: **Carátulas de internet**.

## Desarrollo
- `src/`: código de la app. `src/UI/Island.xaml` es la interfaz.
- `tools/crear-instalador.ps1`: crea `CreaIsland-Setup.exe` en la carpeta `salida`.
- Cada cambio se compila y prueba en Windows con GitHub Actions. Una etiqueta como `v2.6.0` prepara un borrador de Release con ese instalador.
- `Compilar.bat`: compila y actualiza `app\CreaIsland.exe` (requiere el SDK de .NET 8 o posterior).
- `dotnet run --project tests`: ejecuta las comprobaciones en Windows (abre unas ventanas de prueba unos segundos).

## Desinstalación
Desde **Configuración → Aplicaciones instaladas → CreaIsland**, o con `Desinstalar.bat` si instalaste desde el código. Pide administrador si hace falta, quita la tarea, los archivos y las preferencias, y avisa si algo no se pudo borrar. El driver PawnIO se conserva porque otras apps pueden usarlo.

## Apoyar
CreaIsland es gratis. [Así puedes ayudar](APOYAR.md).

## Code signing policy
CreaIsland todavía no está firmada. La política completa está en [FIRMA.md](FIRMA.md).

## Licencia
[MIT](LICENSE). Los componentes de terceros están en [AVISOS-TERCEROS.md](AVISOS-TERCEROS.md).
