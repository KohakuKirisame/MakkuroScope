<img src="Resources/AppIcon.svg" alt="" width="92" align="right">

# MakkuroScope

**A native USB-C, power and display inspector for macOS.** Follow a device through its hubs, compare a cable’s declared capabilities with its active link, or see how battery power changes under load. MakkuroScope runs locally in a window, the menu bar, or Terminal.

## Explore your hardware

- **Ports and cables** — inspect USB-C and MagSafe, USB4, Thunderbolt and DisplayPort links, lane counts, E-marker declarations, and controller faults. Name cables, compare observed sessions and inspect the counters behind each stability score.
- **Power** — view advertised USB-PD options, the selected contract, battery health, charging limits and available live meters. Charts show peaks, time-weighted averages and accumulated energy across observed intervals.
- **Displays** — check pixel and logical resolutions, refresh rates, available modes, HDR, compression and display paths.
- **Devices** — explore the USB tree, search by name or ID, label routes, inspect descriptors and export SVG or JSON. USB storage read/write rates and latency are shown separately from predicted bandwidth and power budget constraints.

Hardware coverage varies by Mac and macOS release. The app uses private interfaces where needed. Missing readings stay unavailable. The charging-path estimate includes the supply and connectors. For an estimate of the cable itself, enter simultaneous meter readings from both ends.

## Build and run

Use macOS 14 or later and Xcode with Swift 6. The project has no third-party dependencies.

```sh
make app
open dist/MakkuroScope.app
```

The app opens in a window on first launch. Choose **Use Menu Bar** for an icon-only menu bar app. Click the waveform icon to refresh the snapshot and open its panel. Choose **Use Window** to bring back the window and Dock icon. MakkuroScope remembers your choice.

The app samples power and port state every two seconds and updates the device tree on hotplug. Choose **Refresh** or press **⌘R** for a full scan. **Copy JSON** copies the displayed snapshot. The command-line tool captures a fresh one each time.

```sh
dist/makkuro
dist/makkuro --json > snapshot.json
dist/makkuro --topology
dist/makkuro --topology svg > devices.svg
dist/makkuro --topology json > devices.json
```

## Local data

Routine monitoring requires no network connection. Cable profiles keep up to 200 observed sessions each in local Application Support. Automatic matching requires a unique cable identity. Unidentified cables can be assigned manually on each connection. Route aliases and display preferences stay on this Mac.

PD controller counters mapped by controller order are labeled as inferred and excluded from scoring. The stability score is the percentage of assessed connections without recorded fault increments. It depends on available counters and observation time. JSON omits missing readings and local matching keys. Exports can contain device names and routes. Review them before sharing.

## License and participation

MakkuroScope is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (AGPL-3.0-only).

In official project workflows, the maintainers prohibit Anthropic, anyone acting on its behalf, and anyone using Anthropic products or services (including Claude and Claude Code) from obtaining MakkuroScope, developing derivative works, or redistributing it. This [participation policy](CONTRIBUTING.md) leaves recipients’ AGPLv3 rights unchanged.
