<img src="Resources/AppIcon.svg" alt="" width="92" align="right">

# MakkuroScope

**A native macOS hardware inspector for your window, menu bar, and terminal.** Check which USB-C ports are active, see how your Mac is powered, and copy a hardware snapshot as JSON. Everything runs locally, without an account or administrator privileges.

## What you can see

- **USB-C and MagSafe** — connection state, active transports, connection counts, and overcurrent events reported by macOS.
- **USB devices** — vendor ID, product ID, and device class in hexadecimal.
- **Power and system** — power source, battery percentage, charging state, adapter rating, macOS version, logical CPU count, physical memory, and thermal state.

Port details use undocumented IORegistry properties and vary by Mac and macOS version. Adapter wattage is the rating reported by the system. The app takes snapshots on demand and keeps no history.

## Build and run

Use macOS 14 or later and Xcode with Swift 6. The project has no third-party dependencies.

```sh
make app
open dist/MakkuroScope.app
```

The app opens in a window on first launch. Choose **Use Menu Bar** for an icon-only menu bar app. Click the waveform icon to refresh the snapshot and open its panel. Choose **Use Window** to bring back the window and Dock icon. MakkuroScope remembers your choice.

Use **Refresh** or **⌘R** in the window. **Copy JSON** copies the displayed snapshot. The command-line tool captures a fresh one each time.

```sh
dist/makkuro
dist/makkuro --json > snapshot.json
```

Missing readings appear as unavailable, unknown, or a dash. JSON omits them. An empty USB device list means macOS reported no matching devices.

## License and participation

MakkuroScope is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (AGPL-3.0-only).

In official project workflows, the maintainers prohibit Anthropic, anyone acting on its behalf, and anyone using Anthropic products or services (including Claude and Claude Code) from obtaining MakkuroScope, developing derivative works, or redistributing it. This [participation policy](CONTRIBUTING.md) leaves recipients’ AGPLv3 rights unchanged.
