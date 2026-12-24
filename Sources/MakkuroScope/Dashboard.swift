// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import Kotodama
import ScopeCore
import Susuwatari
import Calcifer
import Dango
import Homura
import GriefSeed

struct Dashboard: View {
    let monitor: Monitor
    let compact: Bool
    let switchMode: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var lineID: String?

    private var mood: CompanionMood {
        let sample = monitor.snapshot
        return CompanionMood.resolve(
            thermal: sample?.thermalState,
            testing: DriveTestModel.shared.running,
            recording: monitor.flight.active != nil,
            charging: sample?.power?.isCharging,
            battery: sample?.power?.batteryPercent,
            cpu: sample?.silicon.groups.first { $0.id == "cpu" }?.utilizationPercent,
            inspecting: [.explorer, .devices, .ports, .cables, .cards, .sensors, .displays].contains(monitor.page),
            diagnostic: [.diagnostics, .share].contains(monitor.page),
            active: monitor.inspectorVisible && (compact || monitor.appActive),
            dark: scheme == .dark
        )
    }

    private func drawLine() {
        let settings = Presentation.shared
        lineID = settings.lineDeck.draw(from: settings.labels.catalog.lines)
    }

    private var hasCardReader: Bool {
        monitor.page == .cards || monitor.snapshot?.ports?.contains { $0.kind == .sdxc } == true
    }

    var body: some View {
        HStack(spacing: 0) {
            if !compact {
                sidebar
                Divider()
            }
            VStack(spacing: 0) {
                header
                Divider()
                if let snapshot = monitor.snapshot {
                    content(snapshot)
                } else {
                    ProgressView(tr("Reading hardware…")).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                footer
            }
        }
        .background { DashboardBackground() }
        .overlay(alignment: .topLeading) {
            if let lineID {
                Color.black.opacity(0.09)
                    .contentShape(Rectangle())
                    .onTapGesture { self.lineID = nil }
                    .padding(.top, 60)
                MascotView(mood: mood, lineID: lineID, again: drawLine, close: { self.lineID = nil })
                    .padding(.top, 64).padding(.leading, compact ? 20 : 12)
            }
        }
        .onChange(of: monitor.page) { lineID = nil }
        .environment(\.locale, Presentation.shared.language.locale)
        .tint(Palette.accent)
        .frame(minWidth: compact ? 370 : 948, minHeight: compact ? 450 : 630)
        .frame(width: compact ? 370 : nil, height: compact ? 596 : nil)
    }

    private var logo: some View {
        Button(action: drawLine) {
            CompanionPortrait(mood: mood, small: true)
        }
        .buttonStyle(.plain)
        .help(tr("Meet Makkuro") + " · " + tr(mood.caption))
        .accessibilityLabel(tr("Meet Makkuro") + " · " + tr(mood.caption))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                logo
                VStack(alignment: .leading, spacing: 3) {
                    Text("MakkuroScope").font(.headline)
                    if let s = monitor.snapshot {
                        Text("macOS " + s.macOS).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(.bottom, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    navigation(tr("Monitor"), [.overview, .performance, .processes, .sensors, .power])
                    navigation(tr("Connections"), hasCardReader ? [.ports, .cables, .cards, .displays, .devices]
                                                               : [.ports, .cables, .displays, .devices])
                    navigation(tr("Tools"), [.history, .diagnostics, .speedTest, .explorer])
                    navigation(tr("Sharing"), [.share, .statistics, .community])
                }
            }
            Divider()
            navigation(nil, [.customize, .settings])
        }
        .padding(12).frame(width: 197)
        .background(Palette.sidebar)
    }

    @ViewBuilder private func navigation(_ title: String?, _ pages: [InspectorPage]) -> some View {
        if let title {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
                .padding(.leading, 9).padding(.top, 9)
        }
        ForEach(pages) { page in
            let active = monitor.page == page
            Button { monitor.page = page } label: {
                HStack(spacing: 9) {
                    Image(systemName: page.symbol).frame(width: 18)
                        .foregroundStyle(active ? Palette.accent : Color.secondary)
                    Text(page.sidebarTitle).fontWeight(active ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer()
                    if page == .history && monitor.flight.active != nil {
                        Circle().fill(.red).frame(width: 7, height: 7)
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(active ? Palette.selected : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    @ViewBuilder private func content(_ s: Snapshot) -> some View {
        switch monitor.page {
        case .devices where !compact && s.topology != nil:
            if let topology = s.topology { TopologyView(topology: topology) }
        case .explorer:
            ExplorerView(snapshot: s, compact: compact, sharing: monitor.interfaceSharing)
        case .share:
            ShareDiagnosticsView(center: monitor.flight, compact: compact, sharing: monitor.interfaceSharing)
        case .statistics:
            UsageSettingsView(model: monitor.usage, compact: compact, sharing: monitor.interfaceSharing)
        case .community:
            CommunityView(compact: compact)
        case .history:
            HistoryView(center: monitor.flight, compact: compact)
        case .diagnostics:
            DiagnosticsView(center: monitor.flight, compact: compact)
        case .speedTest:
            DriveTestView(compact: compact)
        case .processes:
            ProcessesView(processes: s.processes, compact: compact)
        case .sensors:
            SensorsView(monitor: monitor, compact: compact)
        case .settings:
            PreferencesView(monitor: monitor, compact: compact)
        case .customize:
            CustomizeMetrics(monitor: monitor, compact: compact)
        default:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: compact ? 16 : 20) {
                    switch monitor.page {
                    case .overview:
                        PinnedMetrics(monitor: monitor, compact: compact)
                        overview(s)
                        ports(s)
                        if !compact { usb(s) }
                    case .performance:
                        PerformanceInspector(monitor: monitor, snapshot: s, compact: compact)
                    case .ports:
                        PortInspector(monitor: monitor, snapshot: s, compact: compact)
                    case .cables:
                        CableLibrary(monitor: monitor, snapshot: s, compact: compact)
                    case .cards:
                        CardInspector(monitor: monitor, ports: s.ports ?? [], compact: compact)
                    case .power:
                        if let power = s.power {
                            PowerInspector(monitor: monitor, power: power, compact: compact)
                        } else { Text(tr("Power data unavailable")) }
                    case .displays:
                        DisplayInspector(monitor: monitor, snapshot: s, compact: compact)
                    case .devices:
                        if let topology = s.topology {
                            Text(tr("{0} idle bus ports · {1} theoretical risks", topology.idlePortCount, topology.findings.count))
                            Button(tr("Open device tree in window"), action: switchMode)
                        }
                        usb(s)
                    case .processes, .sensors, .customize, .history, .diagnostics, .speedTest, .community, .statistics, .share, .explorer, .settings: EmptyView()
                    }
                }
                .padding(compact ? 16 : 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.id(monitor.page)
        }
    }

    private var header: some View {
        HStack(spacing: compact ? 7 : 12) {
            if compact {
                logo
                Menu {
                    ForEach(InspectorPage.allCases.filter { $0 != .cards || hasCardReader }) { page in
                        Button { monitor.page = page } label: { Label(page.sidebarTitle, systemImage: page.symbol) }
                    }
                } label: { Text(monitor.page.sidebarTitle).lineLimit(1) }
                .fixedSize()
            } else {
                Text(tr(monitor.page.rawValue)).font(.title2.bold())
            }
            Spacer(minLength: 3)
            if let snapshot = monitor.snapshot {
                HStack(spacing: 6) {
                    if monitor.flight.active != nil {
                        Label("REC", systemImage: "record.circle").foregroundStyle(.red)
                    } else { Circle().fill(Palette.accent).frame(width: 6, height: 6) }
                    if !compact || monitor.flight.active == nil {
                        Text(localDate(snapshot.capturedAt, date: .omitted, time: compact ? .shortened : .standard))
                    }
                }.monospacedDigit().foregroundStyle(.secondary).font(.caption)
            }
            Button { monitor.refresh() } label: {
                Label(tr("Refresh"), systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }
            .help(tr("Refresh snapshot (⌘R)"))
            .disabled(monitor.refreshing)
        }
        .padding(.horizontal, compact ? 14 : 22)
        .padding(.vertical, compact ? 10 : 16)
    }

    private func overview(_ snapshot: Snapshot) -> some View {
        let power = snapshot.power
        let columns = Array(repeating: GridItem(.flexible(), alignment: .leading), count: compact ? 2 : 4)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 15) {
            metric(tr("Logical CPUs"), "\(snapshot.logicalCPUCount)", "cpu")
            metric(tr("Memory"), snapshot.memoryLabel, "memorychip")
            metric(tr("Thermal state"), snapshot.thermalState, "thermometer.medium")
            metric(tr("USB devices"), snapshot.usbDevices.map { String($0.count) }, "cable.connector")
            metric(tr("Power source"), power?.source?.rawValue, "powerplug")
            metric(tr("Battery"), power?.batteryPercent.map { "\($0)%" }, "battery.75percent")
            metric(tr("Charging"), power?.isCharging.map { $0 ? tr("Yes") : tr("No") }, "bolt")
            metric(tr("Adapter rating"), power?.adapterWatts.map { "\($0) W" }, "bolt.circle")
                .help(tr("Adapter wattage reported by macOS, distinct from current power draw."))
        }
        .padding(compact ? 13 : 18)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func metric(_ name: String, _ value: String?, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(Palette.accent)
                Text(name).foregroundStyle(.secondary)
            }
            .font(.caption)
            Text(value.map { translated($0) } ?? tr("Unavailable"))
                .font(compact ? .body.weight(.medium) : .title3.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(value == nil ? .secondary : .primary)
        }
        .accessibilityElement(children: .combine)
    }

    private func heading(_ title: String, source: String) -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Text(source).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func ports(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(tr("Ports and slots"), source: "IOKit")
            if let ports = snapshot.ports {
                if !compact {
                    HStack {
                        Text(tr("Port")).frame(width: 115, alignment: .leading)
                        Text(tr("Status")).frame(width: 125, alignment: .leading)
                        Text(tr("Connection details"))
                        Spacer()
                        counters(tr("Connections"), tr("Overcurrent"))
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(ports) { port in
                    Divider()
                    HStack {
                        Button {
                            monitor.portID = port.id
                            monitor.page = .ports
                        } label: {
                            Label(port.id, systemImage: port.kind.inspectorSymbol)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .buttonStyle(.link)
                        .fontWeight(.medium)
                            .frame(width: compact ? 93 : 115, alignment: .leading)
                        HStack(spacing: 5) {
                            Circle().fill(port.connected == true ? Palette.accent : Color.secondary.opacity(0.5))
                                .frame(width: 7, height: 7)
                            Text(translated(port.statusLabel))
                        }
                        .frame(width: compact ? nil : 125, alignment: .leading)
                        if compact { Spacer() }
                        Text(port.summary(in: snapshot.displays)).foregroundStyle(.secondary)
                            .multilineTextAlignment(compact ? .trailing : .leading)
                        if !compact {
                            Spacer()
                            counters(port.connectionCount.map(String.init) ?? "—",
                                     port.overcurrentCount.map(String.init) ?? "—")
                        }
                    }
                    .font(compact ? .callout : .body)
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text(tr("Port data unavailable")).foregroundStyle(.secondary)
            }
        }
    }

    private func counters(_ connections: String, _ overcurrent: String) -> some View {
        HStack(spacing: 12) {
            Text(connections).frame(width: 82, alignment: .trailing)
            Text(overcurrent).frame(width: 82, alignment: .trailing)
        }
        .monospacedDigit()
    }

    private func usb(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(tr("USB devices"), source: "IOUSBHostDevice")
            if let devices = snapshot.usbDevices {
                if devices.isEmpty {
                    Text(tr("No USB devices reported.")).foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text(tr("Vendor ID")).frame(maxWidth: .infinity, alignment: .leading)
                            Text(tr("Product ID")).frame(maxWidth: .infinity, alignment: .leading)
                            Text(tr("Class")).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        ForEach(devices.indices, id: \.self) { index in
                            Divider()
                            GridRow {
                                Text(devices[index].vendorHex ?? "—")
                                Text(devices[index].productHex ?? "—")
                                Text(devices[index].classHex ?? "—")
                            }
                            .font(.system(.body, design: .monospaced))
                        }
                    }
                    .textSelection(.enabled)
                }
            } else {
                Text(tr("USB device list unavailable.")).foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button(action: switchMode) {
                Label(compact ? tr("Window") : tr("Use Menu Bar"), systemImage: compact ? "macwindow" : "menubar.rectangle")
            }
            .help(compact ? tr("Use Window") : tr("Use Menu Bar"))
            Spacer()
            if !compact, let snapshot = monitor.snapshot {
                ReportMenu(report: .snapshot(snapshot))
            }
            Button(translated(monitor.copyLabel), action: monitor.copyJSON)
                .help(tr("Copy hardware readings without process names or PIDs"))
                .disabled(monitor.snapshot == nil || monitor.refreshing)
            if compact {
                Button(tr("Quit")) { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .controlSize(compact ? .small : .regular)
        .padding(.horizontal, compact ? 12 : 24)
        .padding(.vertical, 12)
    }
}
