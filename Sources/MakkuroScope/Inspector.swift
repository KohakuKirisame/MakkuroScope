// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Susuwatari
import ScopeCore

enum InspectorPage: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case performance = "Performance"
    case processes = "Processes"
    case sensors = "Sensors"
    case ports = "Ports"
    case cables = "Cables"
    case cards = "SD cards"
    case power = "Power"
    case displays = "Displays"
    case devices = "Devices"
    case history = "History"
    case diagnostics = "Diagnostics"
    case speedTest = "Drive test"
    case explorer = "Interfaces"
    case share = "Share report"
    case statistics = "Data sharing"
    case community = "Community"
    case customize = "Customize"
    case settings = "Settings"

    var id: String { rawValue }
    @MainActor var sidebarTitle: String {
        switch self {
        case .power: tr("Power & battery")
        default: tr(rawValue)
        }
    }

    var symbol: String {
        switch self {
        case .overview: "rectangle.grid.2x2"
        case .performance: "chart.xyaxis.line"
        case .processes: "list.bullet.rectangle"
        case .sensors: "thermometer.medium"
        case .history: "clock.arrow.circlepath"
        case .diagnostics: "stethoscope"
        case .speedTest: "externaldrive"
        case .explorer: "point.3.filled.connected.trianglepath.dotted"
        case .share: "square.and.arrow.up"
        case .statistics: "chart.bar"
        case .community: "person.2"
        case .customize: "slider.horizontal.3"
        case .settings: "gearshape"
        case .ports: "cable.connector"
        case .cables: "cable.connector.horizontal"
        case .cards: "sdcard"
        case .power: "bolt"
        case .displays: "display"
        case .devices: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct Readings: View {
    let section: HardwareSection
    var compact = false

    private func displayValue(_ raw: String, label: String) -> String {
        guard !raw.isEmpty else { return tr("None") }
        if ["Name", "Manufacturer", "Description", "Model", "Product", "Driver", "Registry class"].contains(label) ||
            label.hasSuffix("Product Name") || label.hasSuffix("Manufacturer Name") { return raw }
        return translated(raw)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(translated(section.title)).font(.headline)
            ForEach(section.rows.indices, id: \.self) { i in
                let field = section.rows[i]
                if i > 0 { Divider() }
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(field.label == "Medium" ? tr("Cable medium") : field.label == "Refresh" ? tr("Refresh rate") : translated(field.label)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(field.value.map { displayValue($0, label: field.label) } ?? tr("Unavailable"))
                        .foregroundStyle(field.value == nil ? .secondary : .primary)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                        .monospacedDigit()
                }
                .font(compact ? .callout : .body)
            }
        }
        .padding(15)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ReadingSections: View {
    let items: [HardwareSection]
    var compact = false

    var body: some View {
        ForEach(items.indices, id: \.self) { index in
            Readings(section: items[index], compact: compact)
        }
    }
}

struct PortInspector: View {
    let monitor: Monitor
    let compact: Bool

    var body: some View {
        let ports = monitor.portOptions
        if let port = ports.first(where: { $0.id == monitor.portID }) ?? ports.first {
            HStack {
                Picker(tr("Connector"), selection: Binding(get: { port.id }, set: { monitor.portID = $0 })) {
                    ForEach(ports) { item in
                        Label(item.id, systemImage: item.kind.inspectorSymbol).tag(item.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                Spacer()
                if port.kind == .sdxc {
                    Button(tr("SD cards")) { monitor.portID = port.id; monitor.page = .cards }
                } else if port.kind == .hdmi || monitor.displayInventory?.screens?.contains(where: { $0.route?.port == port.id }) == true {
                    Button(tr("Displays")) { monitor.page = .displays }
                } else if port.kind == .ethernet {
                    LivePort(monitor: monitor, id: port.id) { current in
                        if let id = current.usbUplink?.connector, ports.contains(where: { $0.id == id }) {
                            Button(id) { monitor.portID = id }
                        }
                    }
                }
            }
            PortDetails(monitor: monitor, port: port, compact: compact)
        } else {
            ContentUnavailableView(tr("Port data unavailable"), systemImage: "cable.connector")
        }
    }
}

private struct PortDetails: View {
    let monitor: Monitor
    let port: PortOption
    let compact: Bool
    @State private var testPresented = false
    @State private var measuredConnection: UUID?

    var body: some View {
        if port.kind.acceptsCable {
            if let issue = monitor.archiveIssue { Text(translated(issue)).foregroundStyle(.orange) }
            if let attachment = monitor.cableInventory.attachments[port.id] {
                ProfileAssignment(monitor: monitor, portID: port.id).id(attachment)
            }
        }
        LivePort(monitor: monitor, id: port.id) { current in connection(current) }
        if !compact, port.kind.usesAccessoryManager, let attachment = monitor.cableInventory.attachments[port.id] {
            Button(tr("Estimate cable resistance…")) {
                measuredConnection = attachment
                testPresented = true
            }
            .sheet(isPresented: $testPresented) {
                CableMeter(monitor: monitor, portID: port.id, attachment: measuredConnection)
            }
        }
        LivePort(monitor: monitor, id: port.id) { current in
            let traffic = current.trafficMetrics
            if current.connected == true && !traffic.isEmpty {
                MetricTiles(monitor: monitor, ids: traffic.map(\.id), compact: compact)
            }
            ReadingSections(items: current.detailSections.filter { !["Diagnostics", "Measured traffic"].contains($0.title) }, compact: compact)
        }
        let displays = monitor.displayInventory?.screens ?? []
        ForEach(displays.indices, id: \.self) { index in
            if displays[index].route?.port == port.id {
                Readings(section: displays[index].section, compact: compact)
            }
        }
        LiveSnapshot(monitor: monitor) { snapshot in
            ForEach((snapshot.ports ?? []).filter { $0.usbUplink?.connector == port.id }) { adapter in
                PortShortcut(monitor: monitor, port: adapter, displays: snapshot.displays)
            }
        }
    }

    @ViewBuilder private func connection(_ port: Susuwatari.Port) -> some View {
        ForEach(port.diagnostics, id: \.self) { message in
            Label(translated(message), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        if port.connected == true && port.kind.usesAccessoryManager {
            let info = [port.cable?.productType.map { translated($0) },
                        port.cable?.ratedPowerWatts.map { String(format: tr("%g W declared"), $0) },
                        port.connection?.powerRole.map { translated($0) },
                        port.connection?.orientation.map { translated($0) }].compactMap { $0 }
            Text(info.joined(separator: " · ")).font(.headline)
        }
        if port.kind.usesAccessoryManager { stability(port) }
        if port.connected == true && port.kind.usesAccessoryManager && port.cable == nil {
            Text(tr("No cable declaration reported. Active links show demonstrated signaling rates."))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private func stability(_ port: Susuwatari.Port) -> some View {
        let status = monitor.cables.stability(portID: port.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(tr("Port stability"), systemImage: "waveform.path.ecg").font(.headline)
                Spacer()
                Text(status.score.map { "\($0) / 100" } ?? tr("Awaiting samples")).monospacedDigit()
            }
            Text(tr("{0} of {1} observed connections had no recorded fault increments. The score uses available counters only.", status.clean, status.assessed))
                .font(.caption).foregroundStyle(.secondary)
            if let count = monitor.cables.quickReconnects[port.id] {
                Text(tr("{0} reconnects within five seconds of a disconnect. Manual replugging can also cause this pattern.", count))
                    .foregroundStyle(.orange).font(.callout)
            }
            if let current = monitor.cables.current[port.id] {
                if !current.increments.isEmpty {
                    DisclosureGroup(tr("Observed fault increments · ") + (current.failures.map(String.init) ?? "—")) {
                        ForEach(current.increments.keys.sorted(), id: \.self) { key in
                            HStack {
                                Text(key)
                                Spacer()
                                Text(current.increments[key].map(String.init) ?? "—")
                            }.font(.callout)
                        }
                    }
                }
                if let milliohms = current.resistanceMilliohms {
                    LabeledContent(tr("Cable resistance estimate"), value: String(format: "%.1f mΩ", milliohms))
                }
            }
        }
    }
}
