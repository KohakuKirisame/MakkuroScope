// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import ScopeCore
import Susuwatari

extension Susuwatari.Port.Kind {
    var inspectorSymbol: String {
        switch self {
        case .usbC: "cable.connector"
        case .magSafe: "bolt.horizontal"
        case .hdmi: "display"
        case .sdxc: "sdcard"
        case .ethernet: "network"
        }
    }
}

extension Susuwatari.Port {
    @MainActor func summary(in displays: DisplayInventory) -> String {
        if let sdCard {
            if let type = sdCard.cardType, connected == true { return type }
            return sdCard.hostSupportsUHSII == true ? tr("UHS-II reader") : tr("SDXC reader")
        }
        if let hdmi {
            let panels = displays.screens?.filter { $0.route?.port == id } ?? []
            if panels.count == 1, let mode = panels.first?.mode { return mode.label }
            if let hpd = hdmi.hotPlugDetected { return "HPD · " + tr(hpd ? "Yes" : "No") }
            return tr("Built-in HDMI output")
        }
        if let ethernet {
            let origin = ethernet.builtIn == true ? tr("Built-in") : ethernet.attachment
            if let rate = ethernet.negotiatedGbps {
                return origin + " · " + String(format: "%g Gb/s", rate)
            }
            if let maximum = ethernet.hostMaximumGbps {
                return origin + " · " + tr("Up to {0}", String(format: "%g Gb/s", maximum))
            }
            return origin
        }
        return translated(transportLabel)
    }
}

/// Resolve the latest sample only inside the part of the inspector showing this port's readings.
struct LivePort<Content: View>: View {
    let monitor: Monitor
    let id: String
    @ViewBuilder let content: (Susuwatari.Port) -> Content

    var body: some View {
        if let port = monitor.snapshot?.ports?.first(where: { $0.id == id }) {
            content(port)
        }
    }
}

/// Navigate by the same physical port ID used for collection and recording.
struct PortShortcut: View {
    let monitor: Monitor
    let port: Susuwatari.Port
    let displays: DisplayInventory

    var body: some View {
        Button {
            monitor.portID = port.id
            monitor.page = .ports
        } label: {
            HStack(spacing: 10) {
                Image(systemName: port.kind.inspectorSymbol).foregroundStyle(Palette.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(port.id).fontWeight(.semibold)
                    Text(port.summary(in: displays)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(translated(port.statusLabel)).foregroundStyle(.secondary).font(.callout)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).font(.caption)
            }
            .padding(12)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tr("View ports"))
    }
}

struct CardInspector: View {
    let monitor: Monitor
    let compact: Bool

    var body: some View {
        let readers = monitor.portOptions.filter { $0.kind == .sdxc }
        if readers.isEmpty {
            ContentUnavailableView(tr("No SDXC reader reported"), systemImage: "sdcard")
        }
        ForEach(readers) { reader in
            HStack {
                Label(reader.id, systemImage: "sdcard").font(.headline)
                LivePort(monitor: monitor, id: reader.id) { port in
                    Text(translated(port.statusLabel)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("View ports")) {
                    monitor.portID = reader.id
                    monitor.page = .ports
                }
                .buttonStyle(.link)
            }
            LivePort(monitor: monitor, id: reader.id) { port in
                if port.connected == true {
                    MetricTiles(monitor: monitor, ids: port.trafficMetrics.map(\.id), compact: compact)
                } else if port.connected == false {
                    Label(tr("Insert an SD card to inspect its speed class, capacity and write protection."), systemImage: "tray.and.arrow.down")
                        .foregroundStyle(.secondary).font(.callout)
                }
                ReadingSections(items: port.sdCard?.sections ?? [], compact: compact)
            }
        }
    }
}

struct DisplayInspector: View {
    let monitor: Monitor
    let compact: Bool

    var body: some View {
        if let displays = monitor.displayInventory {
            let paths = (displays.screens ?? []).compactMap { $0.route?.port } +
                (displays.unassignedRoutes ?? []).compactMap(\.port)
            LiveSnapshot(monitor: monitor) { snapshot in
                ForEach((snapshot.ports ?? []).filter { $0.kind == .hdmi || paths.contains($0.id) }) { port in
                    PortShortcut(monitor: monitor, port: port, displays: displays)
                }
            }
            if displays.screens == nil { Text(tr("Display modes unavailable")) }
            ReadingSections(items: displays.sections, compact: compact)
        }
    }
}
