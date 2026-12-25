<img src="Resources/AppIcon.svg" alt="" width="92" align="right">

# MakkuroScope

English · [简体中文](README.zh-CN.md)

**A native macOS system monitor and hardware inspector.** Track Apple Silicon performance, find resource-heavy processes and see what your ports and cables negotiated. Record intermittent issues, review the events around a disconnect and export a report. MakkuroScope runs locally in a window, the menu bar and Terminal.

[Website and screenshots](https://makkuroscope.app/) · [Latest release](https://github.com/KohakuKirisame/MakkuroScope/releases/latest) · [Ask a question](https://github.com/KohakuKirisame/MakkuroScope/issues/new)

[Download MakkuroScope 1.0.4 for Apple silicon](https://github.com/KohakuKirisame/MakkuroScope/releases/download/v1.0.4/MakkuroScope-1.0.4-arm64.dmg) · macOS 14 or later · [Release notes](https://github.com/KohakuKirisame/MakkuroScope/releases/tag/v1.0.4)

**New in 1.0.4** — Measure 4 KiB random reads and writes in MB/s and IOPS, and check latency up to P99. Drive test now recognizes SD cards in the built-in slot and handles exFAT temporary files correctly.

Open the DMG and drag **MakkuroScope** into **Applications**. If you are updating, quit the running app first and replace the old copy. The optional CLI and both READMEs are in **Command Line Tools**.

## Gatekeeper

1. Open **MakkuroScope** from **Applications**. If macOS can’t verify the app, dismiss the alert.
2. Go to **System Settings → Privacy & Security**. Scroll to **Security** and find the notice for MakkuroScope.
3. Click **Open Anyway**, authenticate if prompted, then click **Open**.

## Menu bar resource use

**1.0.3 used 33.6% less memory with a built-in desktop pet in our M5 Pro test.** Loading only the frames needed for the current animation reduced the app’s median memory footprint from 44.80 to 29.75 MiB. All nine animations and sixteen gaze directions are preserved.

![M5 Pro results for average single-core CPU, median memory footprint and interrupt wakeups per second. MakkuroScope 1.0.3 used 0.52%, 23.0 MiB and 0.50/s with the pet off, or 0.56%, 29.3 MiB and 0.50/s with it on. Stats 3.1.5 used 1.55%, 40.8 MiB and 6.02/s.](Resources/Stats-comparison.svg)

The first two rows in each group show MakkuroScope sampling every two seconds, first with just the menu bar icon and then with a built-in pet displaying four readings. [Stats 3.1.5](https://github.com/exelban/stats/releases/tag/v3.1.5) used its default CPU, memory, disk, network and battery modules. The apps monitor different things.

We measured the three main processes together for two 60-second runs after warm-up, reversing launch order for the second run. Panels were closed and outbound network access was blocked. CPU is relative to one core. Results vary with hardware, settings and workload.

## Explore your hardware

- **Performance** — switch between overall and CPU cluster views. Plot available CPU, GPU and Neural Engine activity, active frequency and modeled power. Check memory pressure, compression, swap, storage capacity, physical drive traffic and network speeds.
- **Processes** — filter by name or PID, then sort by CPU load, memory footprint, GPU time, CPU power or cumulative CPU energy.
- **Sensors** — browse AppleSMC temperature, voltage, power and fan speed readings. Search by key or filter by sensor type. Fan monitoring is read-only.
- **Ports and cables** — inspect USB-C and MagSafe, USB4, Thunderbolt and DisplayPort links, lane counts, E-marker declarations, and controller faults. Name cables, compare observed sessions and inspect the counters behind each stability score.
- **Wired Ethernet** — compare supported modes up to 10GbE and beyond with the active link speed, duplex, MTU and measured traffic. For a USB network adapter, check the upstream USB path for a slower link. The negotiated mode can identify the medium but cannot certify a cable category.
- **SD cards** — inspect the built-in SDXC reader even when empty. With a card inserted, check its type, speed class, UHS-II capability and active mode, capacity, file systems, write protection and live read/write rates.
- **Power** — view advertised USB-PD options, the selected contract, battery health, charging limits and available live meters. Charts show peaks, time-weighted averages and accumulated energy across observed intervals.
- **Displays** — follow built-in HDMI and adapter paths to the screen. Check hot-plug state, resolution, refresh rate, HDR and compression. Where available, the display's EDID supplies TMDS and FRL limits. Internal DisplayPort bridge rates describe the Mac's side of the connection. HDMI cable ratings stay unknown.
- **Devices** — explore the USB tree, search by name or ID, label routes, inspect descriptors and export SVG or JSON. USB storage read/write rates and latency are shown separately from predicted bandwidth and power budget constraints.
- **Interfaces** — inspect named hardware properties and counters, compare captures across Mac models and macOS builds, and maintain a local compatibility matrix with evidence and verification status.

Hardware coverage varies by Mac and macOS release. The app uses private interfaces where needed. Missing readings stay unavailable. The charging-path estimate includes the supply and connectors. For an estimate of the cable itself, enter simultaneous meter readings from both ends.

## Build and run

Use macOS 14 or later and Xcode with Swift 6. The native app and CLI have no third-party dependencies. The community service has its own JavaScript dependencies.

```sh
make app
open dist/MakkuroScope.app
```

Run `make dmg` to package the app and command-line tools in a disk image. For development signing, put `CODE_SIGN_IDENTITY := Apple Development` in the ignored file `Signing.local.mk`. If you have multiple identities, specify the certificate fingerprint instead. Keep the identity and app location consistent across builds. Without local configuration, builds use ad hoc signing. A command-line `CODE_SIGN_IDENTITY` overrides the file.

On first launch, choose your language, appearance, color scheme, window or menu bar mode and desktop pet visibility. Review two optional ways to improve hardware support. Both start off on a new installation. **Finish setup** saves your choices and starts monitoring. Upgrades from pre-1.0 builds show setup once with existing preferences selected.

Choose **Use Menu Bar** for an icon-only app, then click the waveform to open its panel. **Use Window** brings back the window and Dock icon. MakkuroScope remembers your choice. Enable **Settings → General → Open at login** to start in that mode when you log in to your Mac. If macOS requests approval, use **Open Login Items…** to review it in System Settings.

In **Customize**, pin and reorder readings separately for the window and popover. Choose up to three values to appear beside the menu bar icon. Remove them to keep just the icon. With the panel closed, the app reads pinned sensors and power data. Recording and temperature alerts keep temperature monitoring active. Press **⌘R** for a full scan.

Set **Settings → General → Sampling interval** to a preset or enter a value from 0.5 to 60 seconds in 0.1-second steps. Press Return or leave the field to apply it. The default is two seconds. The window, menu bar, desktop pet and Flight Recorder share this setting. Hotplug events and manual refresh still request an immediate scan. Terminal intervals, controlled experiments and usage reporting keep their own schedules.

Live values and charts update independently of menus and input fields. Longer intervals save power but may miss brief events. To keep normal samples in the same segment, the diagnostic gap threshold is at least 1.5 times the sampling interval. Sleep still resets the sampling baseline.

## Language, appearance and desktop pet

Open **Settings** in the sidebar or menu bar panel, or press **⌘,** in the window. The interface follows the primary system language by default. Choose English, 简体中文, 繁體中文, Français, Deutsch, 日本語 or Español to override it. Unsupported system languages use English.

Choose **Follow System**, **Light** or **Dark** for appearance. Pick one of five palettes or set background and highlight colors separately for light and dark mode. Drop a JPEG, PNG, TIFF, HEIC, AVIF, AV1 still picture or WebP image into the background area and adjust its opacity. The app keeps a local copy up to 4,096 pixels on the long side.

Click the **top-left mascot** in the window or menu bar panel to open **About MakkuroScope**. The portrait and badge follow your selected pet, even if the floating pet is hidden. They respond to charging, recording, inspection, controlled experiments and drive tests. Click the mascot again or choose **Another line** for a new pop-culture riff. The 75 original lines shuffle without repeats until the deck runs out. Press **Esc** to close the card.

The installed version appears below the mascot and its line. **Check for Updates** contacts GitHub only when clicked. If a newer stable release is available, follow the download link to GitHub and install the new DMG.

In **Settings → Desktop pet**, pick a thumbnail to switch between Makkuro, Marisa Kirisame, Mizutsune, Faputa and your imported pets. All four built-ins have nine animated states, sixteen gaze directions and a live status badge. The app remembers your selection. Turn on **Desktop pet** to show the companion above your windows.

Drag it to move, click for a line or right-click for options. Random lines appear every 8–20 minutes and can be turned off. Choose up to six readings. The defaults show power entering the battery and the AppleSMC system power reading (PSTR). Missing measurements display a dash.

Choose **Import** to select a locally installed Codex or Petdex pet, or drop a pet folder, `pet.json`, ZIP, `.pet`, `.petdex` or PNG/WebP sprite sheet on the settings card. The imported copy appears in the same grid and becomes active. Select its thumbnail to remove the local copy. The original stays in its source folder.

Choose **Open Pet Folder** in pet settings or the floating pet’s right-click menu to open `~/Library/Application Support/MakkuroScope/Pets/` in Finder. Right-click a thumbnail and choose **Show in Finder** to locate that imported copy or the built-in resource.

The [built-in source packages](https://github.com/KohakuKirisame/MakkuroScope/tree/main/Sources/Kotodama/Pets) and imported pets use a `pet.json` manifest and an eight-column transparent sprite sheet with 192 × 208 pixel cells. Version 1 sheets are 1,536 × 1,872 pixels. Version 2 adds two rows of gaze directions for a total of 1,536 × 2,288 pixels. SwiftPM packs the built-ins into lossless LZ4 frames at build time. The app decodes frames for the current action on demand. Imported copies keep their PNG or WebP sheets.

## Investigate a problem

1. Open **History**, name a session and select **Start recording**. Add a marker when you notice a problem. The recorder continues in the menu bar until you stop or quit.
2. Select a saved session, filter by time, port, device or metric, then scrub the chart or play it back. Select an event to compare the nearest samples on each side within 60 seconds. Playback compresses long gaps.
3. Review **Diagnostics** for possible causes, confidence, evidence and suggested checks. Under **Alerts**, configure macOS notifications for repeated disconnects, protocol downgrades, power changes and temperature anomalies. Related events can coincide without one causing the other.
4. Save a snapshot, a session or matching findings as CSV, JSON or text. Session exports include all matching pages.

### Test an external drive or SD card

Open **Drive test** in the window and choose a writable external drive or removable SD card, including a card in the built-in slot. The list updates when volumes mount or unmount. Review the target and total writes before confirming. Each test uses a new temporary file, verifies every block and removes only its own file and folder.

| Mode | File size | Measurements |
| --- | --- | --- |
| Sequential | 256 MiB, 1 GiB or 4 GiB | Write and read MB/s |
| Random 4 KiB | 4, 16 or 64 MiB | Write and read MB/s and IOPS, with one full sync after the write pass |
| Latency 4 KiB | 1, 2 or 4 MiB | Mean, P50, P95 and P99 in milliseconds, with a full sync per write |

Both 4 KiB modes issue one request at a time (QD1). They prepare the file, overwrite each block once in random order and read it back in a separate random order. Total writes are twice the file size. MB/s and IOPS exclude preparation and include write synchronization or read verification. Read latency excludes verification. Compare runs with the same mode, size and cache policy. Only sequential rates contribute to optional usage statistics.

## Explore hardware interfaces

Open **Interfaces** to capture the current model, chip, operating system, build and available readings. Search by property or service and filter unknown fields. Save two captures to compare additions, removals, possible renames, structure changes and potential unit changes. A candidate rename keeps both original records.

**Unknown meaning** highlights observed fields without an interpretation. **Not found** lists known properties missing from a completed scan. **Unavailable** identifies readings without a current value. Choose **Assign meaning** to select a quantity, add an optional unit or enter a custom interpretation. **My labels** lets you edit or clear those local labels. They apply to matching field structures on the same Mac model, chip and OS build.

Pair a numeric field with reference measurements or confirm a 5–30 second **Controlled load experiment**. Choose one CPU worker, Metal GPU compute, 64 MiB of memory traffic or an eligible external storage volume. Storage experiments write one temporary 8 MiB file and repeatedly read and verify it before cleanup. Each run adds three seconds of baseline and three seconds of recovery. Cancel at any time.

Select a responsive field to see its measurements, possible interpretation and confidence. Agreement with a known metric does not establish a unit. Save the capture to retain its observations. Manage verified, inferred, failed, unverified and unavailable capabilities under **Compatibility**. Captures, personal labels and matrix files stay local.

## Community and privacy

[Last 7 and 30 days](https://makkuroscope.app/#usage) · [Rolling statistics JSON](https://makkuroscope.app/v3/statistics) · [Interface changes](https://makkuroscope.app/diagnostics#interfaces) · [Reviewed compatibility](https://makkuroscope.app/diagnostics#compatibility)

Routine monitoring works offline. In **Data sharing**, choose hardware compatibility reports and daily usage statistics independently. Both start off. Private diagnostic reports always require a separate action. **Community** loads public data on request.

- **Hardware compatibility** — choose **Send once** without filling in a form, or enable automatic sharing for the current macOS version and future updates. Each report includes the Mac model, macOS version, a list of available interface types and named fields, and a random receipt scoped to this system version. Preview the JSON locally. Measurements, custom probes, saved captures and evidence notes stay on your Mac.
- **Interface changes** — the Worker compares adjacent observed macOS versions on the same Mac model with the same set of probes. It flags unknown type codes and possible additions or removals. Each side needs at least five eligible contributors. Changes require at least five observations and 80% coverage on one side and zero on the other. Missing hardware, permissions and driver changes can affect visibility. These signals remain separate from reviewed compatibility reports.
- **Share report** — choose a finding or recorded interval. Review the exact JSON and authorize sending it to the developer. The complete submission stays in the private backend for up to 90 days. From **My reports**, create a link for 1–168 hours, revoke it or delete the report. Links show only protocol names, cable types and finding categories. This applies to existing links too. Keep this Mac’s Keychain entry to retain management access.
- **Reviewed compatibility** — community contributions require separate permission and developer review. Each published result combines at least five unexpired reports with the same Mac model, major macOS version, protocol or cable type, and compatibility verdict. Vendor and product IDs stay private.
- **First report** — with usage sharing enabled, MakkuroScope checks for recent activity after the first live reading. The check uses a random ID dedicated to usage statistics. When the running version has not yet been confirmed, the app includes its version number. If the last 30 days contain no entry, the app sends its first summary immediately. It continues collecting, then sends only the remaining observations after the UTC day ends. Sending a preview manually closes that day. Retries reuse the frozen submission for up to 35 days.
- **App version** — **Data sharing** shows the running version and the last version confirmed by the service. After an upgrade, the app refreshes the current draft and updates the rolling version group even if it already reported today. This update preserves the installation count, last activity date and measurement totals. Frozen retries keep their original content.
- **Rolling statistics** — open **Community → Load public data** and choose **Last 7 days** or **Last 30 days**. The app and website use the same UTC date ranges, including today. Refresh either view to see newly accepted summaries. Each participating installation counts once per window. Model and version shares use the latest reported value for each field. Power, speed and throughput count valid samples separately. A group can contain a single installation, in which case the distributions reflect its model, versions and measurement ranges.
- **Deduplication** — the service stores a separate digest for each installation dimension and its latest reporting day. Daily histogram totals have no installation key. The daily cleanup removes rolling records older than the 30-day window. Disabling usage sharing erases the installation ID locally. Enabling it again creates a new ID and may count the installation again.

Versions 1.0.1 and later use `/v3/statistics`. The 1.0.0 app reads `/v1/statistics` with its original five-installation minimum. Older clients send after the UTC day ends. Their monthly tokens can count the same installation twice across a month boundary or an upgrade.

Disabling either automatic upload stops retries and clears its pending reports. Accepted aggregate counts cannot be withdrawn. The app excludes serial numbers, hardware UUIDs, paths, network identifiers, process lists, raw logs and free text from submissions. The Worker stores aggregate counters and deduplication receipts separately from private reports in an EU D1 database. GitHub Actions deploys the service and publishes calendar and interface summaries daily at 03:17 UTC.

**Request logs** — [Cloudflare Workers Logs](https://developers.cloudflare.com/workers/observability/logs/workers-logs/) records invocation metadata at a 100% sample rate. Headers can include the client IP address. Query strings are redacted. Invocation logs exclude request and response bodies. Cloudflare’s account settings govern log storage separately from the EU D1 database.

## Terminal

The examples use the repository build. If you copied the **Command Line Tools** folder from the DMG, open Terminal in that folder and replace `dist/makkuro` with `./makkuro`.

```sh
dist/makkuro
dist/makkuro --json > snapshot.json
dist/makkuro --inspect ports
dist/makkuro --inspect cables
dist/makkuro --inspect cards --json
dist/makkuro --inspect displays
dist/makkuro --dashboard --processes --sort memory --limit 8
dist/makkuro --language zh-Hans --live --metrics cpu,memory --count 3
dist/makkuro --list-metrics
dist/makkuro --live --interval 1 --count 10 --metrics cpu,gpu,ane.watts,memory --json
dist/makkuro --watch --metrics disk.read,disk.write,network.in,network.out
dist/makkuro --processes --filter Safari --sort gpu --json
dist/makkuro --topology svg > devices.svg
dist/makkuro --topology json > devices.json
dist/makkuro interfaces > before.json
dist/makkuro interfaces > after.json
dist/makkuro interface-diff before.json after.json --format text
dist/makkuro compatibility --format csv > compatibility.csv
```

The CLI follows the primary system language independently of the app, using English when unsupported. Use `--language` with `system`, `en`, `zh-Hans`, `zh-Hant`, `fr`, `de`, `ja` or `es` for terminal messages. Keep `MakkuroScope_Kotodama.bundle` beside the standalone executable. Metric IDs, structured output and exported reports retain their original format.

`--inspect cables` selects active connections. Use `--inspect ports` to include empty slots and inactive links. Ethernet numbers use the macOS interface unit plus one and can change when adapters are replaced. Look up per-port metrics such as `sdxc.1.read` and `ethernet.1.in` with `--list-metrics`. Pin them in **Customize** or pass them to `--live --metrics`.

`--live` prints each frame. `--watch` prints the initial state and changes at display precision. Both support newline-delimited JSON. `--count` counts observations, including unchanged ones. The first rate calculation needs two readings.

### Reports and saved sessions

```sh
dist/makkuro report --format csv > snapshot.csv
dist/makkuro sessions --format json
dist/makkuro session "$SESSION_ID" --port "USB-C 1" --format json > history.json
dist/makkuro session "$SESSION_ID" --metric cpu --format csv > cpu.csv
dist/makkuro diagnoses "$SESSION_ID" --format text > findings.txt
```

Set `SESSION_ID` to an ID from `makkuro sessions`. Use `--from` and `--through` with ISO 8601 timestamps that include a time zone. The CLI reads saved sessions without starting a recording.

## Reading the numbers

- CPU activity uses active core time. Frequency is weighted by time in active states. IOReport energy differences give average power over the interval. Each engine and cluster requires matching counters. Missing readings appear as a dash and are omitted from JSON.
- In the process list, 100% CPU equals one logical core. GPU time sums concurrent queues and can exceed 1,000 ms per second. Process power and energy cover CPU work only. Permissions and driver support determine which rows have data.
- Memory uses binary units. Disk and network rates use decimal bytes per second. The storage capacity indicator covers the startup volume. I/O rates cover physical drives and Ethernet or Wi-Fi interfaces.
- Sensor family labels marked **≈** are inferred from SMC keys. The raw key is shown with each reading.

## Local data

Process collection runs only while the process inspector is open or when you specify `--processes`. **Copy JSON** excludes process data. **Copy list** in Processes copies the filtered rows, including names and PIDs. Command arguments and environment variables are never collected.

Flight Recorder and notifications are separate and off by default. Recordings stay in `~/Library/Application Support/MakkuroScope/FlightRecorder.sqlite3` until you delete a session. They include performance and power readings, pinned sensors, USB names and routes, port states, events, notes and findings. Recordings exclude process lists, raw logs, hardware UUIDs and serial number fields. The app keeps up to 100 completed drive tests. Deleting a result leaves the tested volume untouched.

Cable profiles keep up to 200 observed sessions each in local Application Support. Automatic matching requires a unique cable identity. Unidentified cables can be assigned manually on each connection. Route aliases and display preferences stay on this Mac.

PD controller counters mapped by controller order are labeled as inferred and excluded from scoring. The stability score is the percentage of assessed connections without recorded fault increments. It depends on available counters and observation time. JSON omits missing readings and local matching keys. Exports can contain device names and routes. Review them before sharing.

## License and participation

MakkuroScope is licensed under the [GNU Affero General Public License, version 3 only](LICENSE) (AGPL-3.0-only).

In official project workflows, the maintainers prohibit Anthropic, anyone acting on its behalf, and anyone using Anthropic products or services (including Claude and Claude Code) from obtaining MakkuroScope, developing derivative works, or redistributing it. This [participation policy](CONTRIBUTING.md) leaves recipients’ AGPLv3 rights unchanged.
