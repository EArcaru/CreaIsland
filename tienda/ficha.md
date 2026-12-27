# Ficha de Microsoft Store

Textos para copiar en Partner Center. `identidad.json` se completa con los datos de la app reservada.

## General
- **Categoría:** Utilidades y herramientas
- **Precio:** gratis
- **Política de privacidad:** https://github.com/EArcaru/CreaIsland/blob/main/PRIVACIDAD.txt
- **Sitio web:** https://github.com/EArcaru/CreaIsland
- **Soporte:** https://github.com/EArcaru/CreaIsland/issues

## Descripción (español)
CreaIsland pone una isla dinámica en la parte superior de tu pantalla, con lo que importa siempre a la vista.

- Música: carátula, controles y colores que cambian con cada canción
- Sistema: CPU, RAM, GPU y velocidad de red
- FPS en juegos, sin modificar el juego (requiere un permiso de Windows, una sola vez)
- Cuánto te queda de Claude y Gemini, si los usas (requiere Claude Code o Antigravity)
- Batería de tus dispositivos Bluetooth
- Se oculta por completo cuando juegas en pantalla completa

Gratis, sin anuncios y de código abierto. La temperatura de la CPU depende de tu equipo y puede no estar disponible.

CreaIsland es un proyecto independiente, sin relación con Anthropic, Google, Spotify ni Microsoft.

## Description (English)
CreaIsland puts a dynamic island at the top of your screen, with what matters always in sight.

- Music: album art, controls and colors that change with every song
- System: CPU, RAM, GPU and network speed
- FPS in games, without modifying the game (needs a one-time Windows permission)
- How much Claude and Gemini usage you have left, if you use them (needs Claude Code or Antigravity)
- Battery of your Bluetooth devices
- Fully hidden while you play in full screen

Free, no ads, open source. CPU temperature depends on your computer and may not be available.

CreaIsland is an independent project, not affiliated with Anthropic, Google, Spotify or Microsoft.

## Por qué usa runFullTrust (para Microsoft)
CreaIsland is a classic desktop app (WPF, .NET Framework 4.8). It needs full trust to draw an always-on-top window over the desktop, detect full-screen apps in order to hide itself, and read system usage (CPU, RAM, GPU, network) and Bluetooth battery levels through Win32 APIs. It runs without administrator rights.

## Notas para la certificación (para Microsoft)
The island appears at the top center of the primary screen when the app starts. It hides by itself while another window covers the top edge of the screen: minimize or move that window, or touch the top edge with the mouse, to see it. Hover over it to expand the panel; right-click it or its tray icon for options. Play music in any player to see the controls.

Optional: the tray option "Show FPS in games..." asks for administrator permission once, only to add the current user to the built-in Windows group "Performance Log Users", which Windows requires to read frame events (ETW). The app itself never runs elevated, installs no drivers or services, and works fully without this option.

Claude and Gemini usage appears only if the user already has those apps installed and open. No account is needed to test the rest.

Source code: https://github.com/EArcaru/CreaIsland

## Capturas
Al menos una, en PNG y de 1366 x 768 o más, tomada en un Windows real. Sin datos personales ni carátulas con derechos de autor.
