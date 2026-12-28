# CreaIsland

[Español](README.md)

A native Dynamic Island for Windows 10 (1903 or later) and Windows 11, built with C# and WPF. No runtime to install.

## Features
- **Music**: cover, title, artist and controls for Spotify, YouTube Music, Edge, Chrome and other players. Colors follow the album art.
- **System**: CPU, RAM, GPU, temperatures, network speed, and FPS while a game is running, without injecting anything into the game.
- **AI usage**: how much you have left in Gemini (Antigravity) and Claude (Claude Code), only while they are open. Optional.
- **Bluetooth**: battery of connected devices.
- **Stays out of your way**: fully hidden while a game or app is full screen on its monitor.
- **English and Spanish**: follows the Windows language.

## Install
Both are free. Install only one: they do not run at the same time.

| | [Microsoft Store](https://apps.microsoft.com/detail/9NM43ZCK0LF1) | [GitHub](https://github.com/EArcaru/CreaIsland/releases/latest) |
|---|---|---|
| Setup | One click, no SmartScreen warning or administrator | `CreaIsland-Setup.exe`, as administrator |
| Updates | Automatic | Manual |
| FPS in games | With a one-time Windows permission | Yes |
| CPU temperature | Only if the PC provides it or LibreHardwareMonitor is open | Full, with the PawnIO driver |

**From GitHub:** download `CreaIsland-Setup.exe` from [Releases](https://github.com/EArcaru/CreaIsland/releases) and follow the steps. It needs administrator permission because the app reads hardware sensors. It opens by itself when you sign in to Windows.

It is not signed yet, so Windows may show a blue SmartScreen warning: **More info → Run anyway**. Each release includes the SHA-256 of the installer.

Uninstall it from **Settings → Installed apps → CreaIsland**.

## Privacy
No servers, ads or tracking. Read the [privacy policy](PRIVACY.txt).

## Support
CreaIsland is free. [Here is how you can help](SUPPORT.md).

## Code signing policy
CreaIsland is not signed yet. See the [code signing policy](FIRMA.md) (in Spanish).

## License
[MIT](LICENSE). Third-party components are listed in [AVISOS-TERCEROS.md](AVISOS-TERCEROS.md).
