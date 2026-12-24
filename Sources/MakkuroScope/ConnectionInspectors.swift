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
    let ports: [Susuwatari.Port]
    let compact: Bool

    var body: some View {
        let readers = ports.filter { $0.sdCard != nil }
        if readers.isEmpty {
            ContentUnavailableView(tr("No SDXC reader reported"), systemImage: "sdcard")
        }
        ForEach(readers) { port in
            HStack {
                Label(port.id, systemImage: "sdcard").font(.headline)
                Text(translated(port.statusLabel)).foregroundStyle(.secondary)
                Spacer()
                Button(tr("View ports")) {
                    monitor.portID = port.id
                    monitor.page = .ports
                }
                .buttonStyle(.link)
            }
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

struct DisplayInspector: View {
    let monitor: Monitor
    let snapshot: Snapshot
    let compact: Bool

    var body: some View {
        let displays = snapshot.displays
        let paths = (displays.screens ?? []).compactMap { $0.route?.port } +
            (displays.unassignedRoutes ?? []).compactMap(\.port)
        ForEach((snapshot.ports ?? []).filter { $0.kind == .hdmi || paths.contains($0.id) }) { port in
            PortShortcut(monitor: monitor, port: port, displays: displays)
        }
        if displays.screens == nil { Text(tr("Display modes unavailable")) }
        ReadingSections(items: displays.sections, compact: compact)
    }
}
