// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import Susuwatari
import Calcifer
import Dango

struct CLIObservation: Encodable, Equatable {
    let id: String
    let label: String
    let value: String
}

struct CLIChange: Encodable {
    let id: String
    let label: String
    let kind: String
    let previous: String?
    let current: String?

    static func compare(previous: [String: CLIObservation], current: [String: CLIObservation]) -> [Self] {
        Set(previous.keys).union(current.keys).sorted().compactMap { key in
            let before = previous[key], after = current[key]
            guard before != after else { return nil }
            return Self(id: key, label: after?.label ?? before!.label,
                        kind: before == nil ? "added" : after == nil ? "removed" : "changed",
                        previous: before?.value, current: after?.value)
        }
    }
}

struct CLIChangeFrame: Encodable {
    let capturedAt: Date
    let observation: Int
    let changes: [CLIChange]
}

enum CLIJSON {
    static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if pretty { encoder.outputFormatting.insert(.prettyPrinted) }
        return encoder
    }

    static func encode<T: Encodable>(_ value: T, pretty: Bool = false) throws -> String {
        String(decoding: try encoder(pretty: pretty).encode(value), as: UTF8.self)
    }
}

struct CLIFrame {
    let snapshot: Snapshot
    let options: CLIOptions
    let availableMetrics: [Metric]
    let metrics: [Metric]
    let processes: [ProcessReading]?
    let matchedProcessCount: Int?

    init(snapshot: Snapshot, options: CLIOptions, knownMetrics: [String: Metric]) throws {
        self.snapshot = snapshot
        self.options = options
        let available = snapshot.metrics
        availableMetrics = available
        let byID = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if let requested = options.metricIDs {
            let unknown = requested.filter { byID[$0] == nil && knownMetrics[$0] == nil }
            guard unknown.isEmpty else {
                throw CLIError("Unknown metric ID(s): \(unknown.joined(separator: ", ")). Use --list-metrics.")
            }
            metrics = requested.compactMap { byID[$0] ?? knownMetrics[$0] }
        } else if options.mode == .report {
            metrics = available.filter { !$0.section.hasPrefix("SMC ") || $0.unit == .fans }
        } else {
            metrics = Metric.terminalDefaults.compactMap { byID[$0] }
        }
        if options.processes, let rows = snapshot.processes {
            let ordered = options.order.ordered(rows, filter: options.filter,
                                                ascending: options.order == .name || options.order == .pid)
            matchedProcessCount = ordered.count
            processes = Array(ordered.prefix(options.limit))
        } else {
            matchedProcessCount = nil
            processes = nil
        }
    }

    var states: [CLIObservation] {
        var result: [CLIObservation] = []
        func add(_ id: String, _ label: String, _ value: String?) {
            result.append(.init(id: id, label: label, value: value ?? "Unavailable"))
        }
        add("state.memory-pressure", "Memory pressure", snapshot.system.memoryPressure)
        add("state.thermal", "Thermal state", snapshot.thermalState)
        add("state.silicon", "Silicon sampling", snapshot.silicon.status)
        add("state.power-source", "Power source", snapshot.power?.source?.rawValue)
        add("state.charging", "Charging", snapshot.power?.isCharging.map { $0 ? "Yes" : "No" })
        if let ports = snapshot.ports {
            add("state.ports", "Built-in ports", ports.isEmpty ? "None reported" : "Available")
            for port in ports {
                add("port.\(port.id).connection", port.id + " connection", port.statusLabel)
                add("port.\(port.id).transport", port.id + " transport", port.transportLabel)
                for (index, link) in port.links.enumerated() {
                    let active = link.active.map { $0 ? "active" : "inactive" } ?? "unknown"
                    let speed = link.negotiatedGbps.map { String(format: "%.2f Gb/s", $0) } ?? "unavailable speed"
                    add("port.\(port.id).link.\(index)", port.id + " " + link.protocolName, active + ", " + speed)
                }
                if let liquid = port.health?.liquidDetected {
                    add("port.\(port.id).liquid", port.id + " liquid detected", liquid ? "Yes" : "No")
                }
            }
        } else {
            add("state.ports", "Built-in ports", nil)
        }
        if options.processes {
            add("state.processes", "Process sampling", processes == nil ? nil : "Available")
        }
        add("state.usb", "USB inventory", snapshot.topology.map { "\($0.devices.count) devices" })
        return result
    }

    var topologyObservations: [CLIObservation] {
        var result: [CLIObservation] = []
        func visit(_ node: USBTopologyNode, parent: String?) {
            result.append(.init(id: "usb." + node.id, label: "USB " + CLITerminal.clean(node.name),
                                value: "\(node.kind.rawValue) · \(node.speedLabel) · route \(node.id) · parent \(parent ?? "root")"))
            for child in node.children { visit(child, parent: node.id) }
        }
        for root in snapshot.topology?.nodes ?? [] { visit(root, parent: nil) }
        return result
    }

    var observations: [String: CLIObservation] {
        var entries = states + topologyObservations
        entries += metrics.map { .init(id: "metric." + $0.id, label: $0.name, value: $0.text) }
        entries += (processes ?? []).map { process in
            .init(id: "process." + process.id, label: "PID \(process.pid) \(CLITerminal.clean(process.name))",
                  value: Self.processValues(process))
        }
        return Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func json(pretty: Bool) throws -> String {
        if options.metricIDs != nil {
            struct Selection: Encodable {
                let capturedAt: Date
                let metrics: [Metric]
                let states: [CLIObservation]
                let processes: [ProcessReading]?
            }
            return try CLIJSON.encode(Selection(capturedAt: snapshot.capturedAt, metrics: metrics,
                                               states: states, processes: processes), pretty: pretty)
        }
        return try CLIJSON.encode(snapshot.projecting(processes: processes), pretty: pretty)
    }

    var header: String { "MakkuroScope  " + snapshot.capturedAt.ISO8601Format() }

    static func processValues(_ process: ProcessReading) -> String {
        let cpu = Metric.Unit.percent.formatted(process.cpuPercent)
        let memory = Metric.Unit.bytes.formatted(process.memoryBytes.map { Double($0) })
        let gpu = process.gpuTimeMillisecondsPerSecond.map { String(format: "%.1f ms/s", $0) } ?? "—"
        let watts = Metric.Unit.power.formatted(process.watts)
        let joules = process.cpuEnergyJoules.map { String(format: "%.2f J", $0) } ?? "—"
        return "CPU \(cpu) · RAM \(memory) · GPU \(gpu) · CPU \(watts) · CPU \(joules)"
    }

    var monitorText: String {
        var lines = [header]
        lines += metrics.map { "  \($0.name): \($0.text)" }
        lines += states.map { "  \($0.label): \($0.value)" }
        lines += processLines(width: nil)
        return lines.map(CLITerminal.clean).joined(separator: "\n")
    }

    func processLines(width: Int?) -> [String] {
        guard options.processes else { return [] }
        guard let processes else { return ["", "Processes: Unavailable"] }
        let total = matchedProcessCount ?? processes.count
        var lines = ["", "Processes · \(processes.count) of \(total) matches · sorted by \(options.order.title)"]
        guard !processes.isEmpty else { return lines + ["  No matching processes"] }
        if let width, width < 100 {
            for process in processes {
                lines.append("\(process.pid)  \(CLITerminal.clean(process.name))")
                let cpu = Metric.Unit.percent.formatted(process.cpuPercent)
                let memory = Metric.Unit.bytes.formatted(process.memoryBytes.map { Double($0) })
                let gpu = process.gpuTimeMillisecondsPerSecond.map { String(format: "%.1f ms/s", $0) } ?? "—"
                lines.append("  CPU \(cpu) · RAM \(memory)")
                lines.append("  GPU \(gpu) · CPU \(Metric.Unit.power.formatted(process.watts))")
                lines.append("  CPU energy \(process.cpuEnergyJoules.map { String(format: "%.2f J", $0) } ?? "—")")
            }
        } else {
            lines.append("    PID    CPU %         MEMORY    GPU ms/s      CPU W        CPU J  NAME")
            for process in processes {
                let values = [
                    CLITerminal.padded(String(process.pid), to: 7),
                    CLITerminal.padded(Metric.Unit.percent.formatted(process.cpuPercent), to: 8),
                    CLITerminal.padded(Metric.Unit.bytes.formatted(process.memoryBytes.map { Double($0) }), to: 14),
                    CLITerminal.padded(process.gpuTimeMillisecondsPerSecond.map { String(format: "%.1f", $0) } ?? "—", to: 11),
                    CLITerminal.padded(Metric.Unit.power.formatted(process.watts), to: 10),
                    CLITerminal.padded(process.cpuEnergyJoules.map { String(format: "%.2f", $0) } ?? "—", to: 12),
                    "  " + CLITerminal.clean(process.name)
                ]
                lines.append(values.joined())
            }
        }
        return lines
    }

    func changeText(_ changes: [CLIChange], observation: Int) -> String {
        ([header + " · observation \(observation)"] + changes.map { change in
            switch change.kind {
            case "added": "  + \(change.label): \(change.current ?? "—")"
            case "removed": "  - \(change.label): \(change.previous ?? "—")"
            default: "  ~ \(change.label): \(change.previous ?? "—") → \(change.current ?? "—")"
            }
        }).map(CLITerminal.clean).joined(separator: "\n")
    }

    var fullReport: String {
        var lines = [header,
                     "macOS \(snapshot.macOS) · \(snapshot.logicalCPUCount) logical CPUs · \(snapshot.memoryLabel) memory",
                     "Thermal state: \(snapshot.thermalState ?? "Unavailable")",
                     "Power source: \(snapshot.power?.source?.rawValue ?? "Unavailable")",
                     "Battery: \(snapshot.power?.batteryPercent.map { "\($0)%" } ?? "Unavailable")",
                     "Charging: \(snapshot.power?.isCharging.map { $0 ? "Yes" : "No" } ?? "Unavailable")",
                     "Adapter rating: \(snapshot.power?.adapterWatts.map { "\($0) W" } ?? "Unavailable")",
                     "", "System monitoring"]
        lines += metrics.map { "  \($0.name): \($0.text)" }
        lines.append("  Memory pressure: \(snapshot.system.memoryPressure ?? "Unavailable")")
        lines.append("  Silicon sampling: \(snapshot.silicon.status)")
        lines.append("  Swap capacity: \(Metric.Unit.bytes.formatted(snapshot.system.swapTotalBytes.map { Double($0) }))")
        lines.append("  Startup volume capacity: \(Metric.Unit.bytes.formatted(snapshot.system.diskTotalBytes.map { Double($0) }))")
        for section in ["SMC temperature", "SMC power", "SMC voltage"] {
            let sensors = availableMetrics.filter { $0.section == section }
            guard let unit = sensors.first?.unit else { continue }
            let values = sensors.compactMap(\.value).filter(\.isFinite)
            let range = values.min().flatMap { minimum in values.max().map { unit.formatted(minimum) + "–" + unit.formatted($0) } }
            lines.append("  \(section): \(values.count)/\(sensors.count) readable" + (range.map { " · range " + $0 } ?? ""))
        }
        lines.append("  Use --list-metrics and --metrics ID,ID to inspect individual sensors; --json includes every reading.")
        lines += processLines(width: nil)
        func sections(_ items: [HardwareSection]) -> [String] {
            items.flatMap { ["  \($0.title)"] + $0.rows.map { "    \($0.label): \($0.value ?? "Unavailable")" } }
        }
        if let ports = snapshot.ports {
            for port in ports {
                lines += ["", "\(port.id) · \(port.statusLabel) · \(port.transportLabel)"]
                lines += sections(port.detailSections)
            }
        } else { lines.append("Built-in port data unavailable") }
        lines += ["", "Power"]
        lines += snapshot.power.map { sections($0.detailSections) } ?? ["  Unavailable"]
        lines += ["", "Displays"] + sections(snapshot.displays.sections)
        if snapshot.displays.screens == nil { lines.append("  Display modes unavailable") }
        for device in snapshot.usbDevices ?? [] {
            lines.append("USB · VID \(device.vendorHex ?? "—") · PID \(device.productHex ?? "—") · Class \(device.classHex ?? "—")")
        }
        let report = lines.map(CLITerminal.clean).joined(separator: "\n")
        return report + "\n\n" + CLITerminal.cleanMultiline(snapshot.topology?.textReport ?? "USB topology unavailable")
    }

    func dashboard(width: Int, height: Int) -> String {
        var lines = [header, "Every \(options.interval)s · Ctrl-C to stop · — unavailable"]
        let columns = max(1, width / 32)
        for start in stride(from: 0, to: metrics.count, by: columns) {
            let row = metrics[start..<min(start + columns, metrics.count)]
            lines.append(row.map { CLITerminal.padded("\($0.shortName)  \($0.text)", to: width / columns, leading: false) }.joined())
        }
        lines.append("Pressure \(snapshot.system.memoryPressure ?? "—") · Thermal \(snapshot.thermalState ?? "—")")
        lines.append("Power \(snapshot.power?.source?.rawValue ?? "—") · Silicon \(snapshot.silicon.status)")
        for port in snapshot.ports ?? [] {
            lines.append("\(port.id)  \(port.statusLabel) · \(port.transportLabel)")
        }
        lines += processLines(width: width)
        // Keep the last terminal row free so a newline cannot scroll the frame.
        let budget = max(1, height - 1)
        if lines.count > budget {
            let hidden = lines.count - max(0, budget - 1)
            lines = Array(lines.prefix(max(0, budget - 1))) + ["… \(hidden) more lines; use --metrics or --limit to focus"]
        }
        return lines.map { CLITerminal.clipped($0, to: max(1, width - 1)) }.joined(separator: "\n")
    }
}
