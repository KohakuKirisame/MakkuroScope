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
    case power = "Power"
    case displays = "Displays"
    case devices = "Devices"
    case history = "History"
    case diagnostics = "Diagnostics"
    case speedTest = "Drive test"
    case explorer = "Interfaces"
    case share = "Share report"
    case statistics = "Usage statistics"
    case community = "Community"
    case customize = "Customize"

    var id: String { rawValue }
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
        case .ports: "cable.connector"
        case .cables: "cable.connector.horizontal"
        case .power: "bolt"
        case .displays: "display"
        case .devices: "point.3.connected.trianglepath.dotted"
        }
    }
}

struct Readings: View {
    let section: HardwareSection
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(section.title).font(.headline)
            ForEach(section.rows.indices, id: \.self) { i in
                let field = section.rows[i]
                if i > 0 { Divider() }
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(field.label).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(field.value.flatMap { $0.isEmpty ? "None" : $0 } ?? "Unavailable")
                        .foregroundStyle(field.value == nil ? .secondary : .primary)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                        .monospacedDigit()
                }
                .font(compact ? .callout : .body)
            }
        }
        .padding(15)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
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
    let ports: [Susuwatari.Port]
    let compact: Bool
    @State private var testPresented = false
    @State private var measuredConnection: UUID?

    var body: some View {
        if let port = ports.first(where: { $0.id == monitor.portID }) ?? ports.first {
            Picker("Connector", selection: Binding(get: { port.id }, set: { monitor.portID = $0 })) {
                ForEach(ports) { Text($0.id).tag($0.id) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let issue = monitor.archiveIssue { Text(issue).foregroundStyle(.orange) }
            if port.connected == true {
                ProfileAssignment(monitor: monitor, portID: port.id)
                    .id(monitor.cables.current[port.id]?.id)
            }
            ForEach(port.diagnostics, id: \.self) { message in
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if port.connected == true {
                let info = [port.cable?.productType,
                            port.cable?.ratedPowerWatts.map { String(format: "%g W declared", $0) },
                            port.connection?.powerRole,
                            port.connection?.orientation].compactMap { $0 }
                Text(info.joined(separator: " · ")).font(.headline)
            }
            stability(port)
            if port.connected == true {
                if port.cable == nil {
                    Text("No cable declaration reported. Active links show demonstrated signaling rates.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if !compact {
                    Button("Estimate cable resistance…") {
                        measuredConnection = monitor.cables.current[port.id]?.id
                        testPresented = true
                    }
                        .sheet(isPresented: $testPresented) {
                            CableMeter(monitor: monitor, portID: port.id,
                                       attachment: measuredConnection)
                        }
                }
            }
            ReadingSections(items: port.detailSections.filter { $0.title != "Diagnostics" }, compact: compact)
        } else {
            ContentUnavailableView("Port data unavailable", systemImage: "cable.connector")
        }
    }

    private func stability(_ port: Susuwatari.Port) -> some View {
        let status = monitor.cables.stability(portID: port.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Port stability", systemImage: "waveform.path.ecg").font(.headline)
                Spacer()
                Text(status.score.map { "\($0) / 100" } ?? "Awaiting samples").monospacedDigit()
            }
            Text("\(status.clean) of \(status.assessed) observed connections had no recorded fault increments. The score uses available counters only.")
                .font(.caption).foregroundStyle(.secondary)
            if let count = monitor.cables.quickReconnects[port.id] {
                Text("\(count) reconnects within five seconds of a disconnect. Manual replugging can also cause this pattern.")
                    .foregroundStyle(.orange).font(.callout)
            }
            if let current = monitor.cables.current[port.id] {
                if !current.increments.isEmpty {
                    DisclosureGroup("Observed fault increments · " + (current.failures.map(String.init) ?? "—")) {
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
                    LabeledContent("Cable resistance estimate", value: String(format: "%.1f mΩ", milliohms))
                }
            }
        }
    }
}
