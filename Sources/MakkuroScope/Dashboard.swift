// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import ScopeCore

struct Dashboard: View {
    let monitor: Monitor
    let compact: Bool
    let switchMode: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                if let snapshot = monitor.snapshot {
                    VStack(alignment: .leading, spacing: compact ? 18 : 24) {
                        overview(snapshot)
                        ports(snapshot)
                        usb(snapshot)
                    }
                    .padding(compact ? 16 : 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ProgressView("Reading hardware…").padding(40)
                }
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: compact ? 370 : 690, minHeight: 450)
        .frame(width: compact ? 370 : nil, height: compact ? 596 : nil)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: compact ? 38 : 54, height: compact ? 38 : 54)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(compact ? "MakkuroScope" : "Hardware overview")
                    .font(compact ? .headline : .title2.bold())
                if let snapshot = monitor.snapshot {
                    HStack(spacing: 5) {
                        Text("macOS \(snapshot.macOS)")
                        Text("·")
                        Text(snapshot.capturedAt.formatted(date: .omitted, time: .standard))
                            .monospacedDigit()
                            .help(snapshot.capturedAt.formatted(date: .abbreviated, time: .standard))
                    }
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                }
            }
            Spacer()
            Button(action: monitor.refresh) {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help("Refresh snapshot (⌘R)")
            .disabled(monitor.refreshing)
        }
        .padding(.horizontal, compact ? 16 : 22)
        .padding(.vertical, compact ? 12 : 16)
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
                        Text(port.id).fontWeight(.medium)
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
            Button(monitor.copyLabel, action: monitor.copyJSON)
                .disabled(monitor.snapshot == nil || monitor.refreshing)
            if compact {
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
        .padding(.horizontal, compact ? 16 : 24)
        .padding(.vertical, 12)
    }
}
