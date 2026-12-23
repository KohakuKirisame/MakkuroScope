// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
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

    @State private var showMascot = false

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
                    ProgressView("Reading hardware…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                footer
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: compact ? 370 : 906, minHeight: compact ? 450 : 630)
        .frame(width: compact ? 370 : nil, height: compact ? 596 : nil)
    }

    private var logo: some View {
        Button { showMascot.toggle() } label: {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 38, height: 38)
        }
        .buttonStyle(.plain)
        .help("Meet Makkuro")
        .accessibilityLabel("Meet Makkuro")
        .popover(isPresented: $showMascot) { MascotView() }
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
                    navigation("Monitor", [.overview, .performance, .processes, .sensors, .power])
                    navigation("Connections", [.ports, .cables, .displays, .devices])
                    navigation("Tools", [.history, .diagnostics, .speedTest, .explorer])
                    navigation("Sharing", [.share, .statistics, .community])
                }
            }
            Divider()
            navigation(nil, [.customize])
        }
        .padding(14).frame(width: 184)
        .background(.regularMaterial)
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
                        .foregroundStyle(active ? Color.teal : Color.secondary)
                    Text(page.rawValue).fontWeight(active ? .semibold : .regular).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer()
                    if page == .history && monitor.flight.active != nil {
                        Circle().fill(.red).frame(width: 7, height: 7)
                    }
                }
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(active ? Color.teal.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 8))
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
            ExplorerView(snapshot: s, compact: compact)
        case .share:
            ShareDiagnosticsView(center: monitor.flight, compact: compact)
        case .statistics:
            UsageSettingsView(model: monitor.usage, compact: compact)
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
                        PortInspector(monitor: monitor, ports: s.ports ?? [], compact: compact)
                    case .cables:
                        CableLibrary(monitor: monitor, compact: compact)
                    case .power:
                        if let power = s.power {
                            PowerInspector(monitor: monitor, power: power, compact: compact)
                        } else { Text("Power data unavailable") }
                    case .displays:
                        if s.displays.screens == nil { Text("Display modes unavailable") }
                        ReadingSections(items: s.displays.sections, compact: compact)
                    case .devices:
                        if let topology = s.topology {
                            Text("\(topology.idlePortCount) idle bus ports · \(topology.findings.count) theoretical risks")
                            Button("Open device tree in window", action: switchMode)
                        }
                        usb(s)
                    case .processes, .sensors, .customize, .history, .diagnostics, .speedTest, .community, .statistics, .share, .explorer: EmptyView()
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
                    ForEach(InspectorPage.allCases) { page in
                        Button { monitor.page = page } label: { Label(page.rawValue, systemImage: page.symbol) }
                    }
                } label: { Text(monitor.page.rawValue) }
                .fixedSize()
            } else {
                Text(monitor.page.rawValue).font(.title2.bold())
            }
            Spacer()
            if let snapshot = monitor.snapshot {
                HStack(spacing: 6) {
                    if monitor.flight.active != nil {
                        Label("REC", systemImage: "record.circle").foregroundStyle(.red)
                    } else { Circle().fill(Color.teal).frame(width: 6, height: 6) }
                    Text(snapshot.capturedAt.formatted(date: .omitted, time: .standard))
                }.monospacedDigit().foregroundStyle(.secondary).font(.caption)
            }
            Button { monitor.refresh() } label: {
                Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
            }
            .help("Refresh snapshot (⌘R)")
            .disabled(monitor.refreshing)
        }
        .padding(.horizontal, compact ? 14 : 22)
        .padding(.vertical, compact ? 10 : 16)
    }

    private func overview(_ snapshot: Snapshot) -> some View {
        let power = snapshot.power
        let columns = Array(repeating: GridItem(.flexible(), alignment: .leading), count: compact ? 2 : 4)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 15) {
            metric("Logical CPUs", "\(snapshot.logicalCPUCount)", "cpu")
            metric("Memory", snapshot.memoryLabel, "memorychip")
            metric("Thermal state", snapshot.thermalState, "thermometer.medium")
            metric("USB devices", snapshot.usbDevices.map { String($0.count) }, "cable.connector")
            metric("Power source", power?.source?.rawValue, "powerplug")
            metric("Battery", power?.batteryPercent.map { "\($0)%" }, "battery.75percent")
            metric("Charging", power?.isCharging.map { $0 ? "Yes" : "No" }, "bolt")
            metric("Adapter rating", power?.adapterWatts.map { "\($0) W" }, "bolt.circle")
                .help("Adapter wattage reported by macOS, distinct from current power draw.")
        }
        .padding(compact ? 13 : 18)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }

    private func metric(_ name: String, _ value: String?, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(.teal)
                Text(name).foregroundStyle(.secondary)
            }
            .font(.caption)
            Text(value ?? "Unavailable")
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
            heading("Built-in ports", source: "IOAccessoryManager")
            if let ports = snapshot.ports {
                if !compact {
                    HStack {
                        Text("Port").frame(width: 115, alignment: .leading)
                        Text("Status").frame(width: 125, alignment: .leading)
                        Text("Active transports")
                        Spacer()
                        counters("Connections", "Overcurrent")
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(ports) { port in
                    Divider()
                    HStack {
                        Button(port.id) {
                            monitor.portID = port.id
                            monitor.page = .ports
                        }
                        .buttonStyle(.link)
                        .fontWeight(.medium)
                            .frame(width: compact ? 88 : 115, alignment: .leading)
                        HStack(spacing: 5) {
                            Circle().fill(port.connected == true ? Color.teal : Color.secondary.opacity(0.5))
                                .frame(width: 7, height: 7)
                            Text(port.statusLabel)
                        }
                        .frame(width: compact ? nil : 125, alignment: .leading)
                        if compact { Spacer() }
                        Text(port.transportLabel).foregroundStyle(.secondary)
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
                Text("Built-in port data unavailable on this Mac.").foregroundStyle(.secondary)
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
            heading("USB devices", source: "IOUSBHostDevice")
            if let devices = snapshot.usbDevices {
                if devices.isEmpty {
                    Text("No USB devices reported.").foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("Vendor ID").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Product ID").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Class").frame(maxWidth: .infinity, alignment: .leading)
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
                Text("USB device list unavailable.").foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button(action: switchMode) {
                Label(compact ? "Use Window" : "Use Menu Bar", systemImage: compact ? "macwindow" : "menubar.rectangle")
            }
            Spacer()
            if !compact, let snapshot = monitor.snapshot {
                ReportMenu(report: .snapshot(snapshot))
            }
            Button(monitor.copyLabel, action: monitor.copyJSON)
                .help("Copy hardware readings without process names or PIDs")
                .disabled(monitor.snapshot == nil || monitor.refreshing)
            if compact {
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(.horizontal, compact ? 16 : 24)
        .padding(.vertical, 12)
    }
}
