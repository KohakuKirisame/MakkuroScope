// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Kotodama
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
    private let presentation = CLIText.context.get()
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
                throw CLIError(cliText("Unknown metric ID(s): {0}. Use --list-metrics.", unknown.joined(separator: ", ")))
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
            add("state.ports", "Ports and slots", ports.isEmpty ? "None reported" : "Available")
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
            add("state.ports", "Ports and slots", nil)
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

    private func shown(_ value: String) -> String { presentation.render(value) }

    private func observationLabel(_ label: String, id: String) -> String {
        // Names and identifiers are data, even when they happen to match a catalog key.
        if id.hasPrefix("process.") || id.hasPrefix("usb.") { return label }
        if id.hasPrefix("port.") {
            for suffix in [" connection", " transport", " liquid detected"] where label.hasSuffix(suffix) {
                return cliText("{0}" + suffix, String(label.dropLast(suffix.count)))
            }
            if let suffix = snapshot.ports?.first(where: { id.hasPrefix("port." + $0.id + ".link.") })?.id {
                return suffix + " " + shown(String(label.dropFirst(suffix.count + 1)))
            }
            return label
        }
        return shown(label)
    }

    private func observationValue(_ value: String, id: String) -> String {
        if id.hasPrefix("process.") || id.hasPrefix("metric.") { return value }
        if id.hasPrefix("usb.") {
            let parts = value.components(separatedBy: " · ")
            guard parts.count == 4, parts[2].hasPrefix("route "), parts[3].hasPrefix("parent ") else { return value }
            let parent = String(parts[3].dropFirst(7))
            return cliText("{0} · {1} · route {2} · parent {3}", shown(parts[0]), shown(parts[1]),
                           String(parts[2].dropFirst(6)), parent == "root" ? cliText("Root") : parent)
        }
        if id.contains(".link.") {
            return value.components(separatedBy: ", ").map(shown).joined(separator: ", ")
        }
        return shown(value)
    }

    var monitorText: String {
        var lines = [header]
        lines += metrics.map { "  \(shown($0.name)): \($0.text)" }
        lines += states.map { "  \(observationLabel($0.label, id: $0.id)): \(observationValue($0.value, id: $0.id))" }
        lines += processLines(width: nil)
        return lines.map(CLITerminal.clean).joined(separator: "\n")
    }

    func processLines(width: Int?) -> [String] {
        guard options.processes else { return [] }
        guard let processes else { return ["", cliText("Processes") + ": " + cliText("Unavailable")] }
        let total = matchedProcessCount ?? processes.count
        var lines = ["", cliText("Processes · {0} of {1} matches · sorted by {2}",
                                String(processes.count), String(total), shown(options.order.title))]
        guard !processes.isEmpty else { return lines + ["  " + cliText("No matching processes")] }
        if let width, width < 100 {
            for process in processes {
                lines.append("\(process.pid)  \(CLITerminal.clean(process.name))")
                let cpu = Metric.Unit.percent.formatted(process.cpuPercent)
                let memory = Metric.Unit.bytes.formatted(process.memoryBytes.map { Double($0) })
                let gpu = process.gpuTimeMillisecondsPerSecond.map { String(format: "%.1f ms/s", $0) } ?? "—"
                lines.append("  CPU \(cpu) · RAM \(memory)")
                lines.append("  GPU \(gpu) · CPU \(Metric.Unit.power.formatted(process.watts))")
                lines.append("  " + cliText("CPU energy") + " " + (process.cpuEnergyJoules.map { String(format: "%.2f J", $0) } ?? "—"))
            }
        } else {
            let columns = [("PID", 7), ("CPU %", 8), ("Memory", 14), ("GPU ms/s", 11), ("CPU W", 10), ("CPU J", 12)]
            lines.append(columns.map { CLITerminal.padded(CLITerminal.clipped(shown($0.0), to: $0.1 - 1), to: $0.1) }.joined()
                         + "  " + cliText("Name"))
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
        ([header + " · " + cliText("observation {0}", String(observation))] + changes.map { change in
            let label = observationLabel(change.label, id: change.id)
            let before = change.previous.map { observationValue($0, id: change.id) } ?? "—"
            let after = change.current.map { observationValue($0, id: change.id) } ?? "—"
            switch change.kind {
            case "added": return "  + \(label): \(after)"
            case "removed": return "  - \(label): \(before)"
            default: return "  ~ \(label): \(before) → \(after)"
            }
        }).map(CLITerminal.clean).joined(separator: "\n")
    }

    private func hardwareLines(_ section: HardwareSection, title: String? = nil) -> [String] {
        let dataLabels: Set<String> = ["Name", "Manufacturer", "Description", "Model", "Product", "Product Name",
            "Manufacturer Name", "Product Type Description", "Device Version", "Driver", "Registry class"]
        return ["  " + (title ?? shown(section.title))] + section.rows.map { row in
            let localizedLabel = row.label == "Medium" ? cliText("Cable medium") : row.label == "Refresh" ? cliText("Refresh rate") : shown(row.label)
            let value: String
            if let raw = row.value {
                if dataLabels.contains(row.label) || (row.label == "Connection path" && raw != "Internal") {
                    value = raw
                } else { value = shown(raw) }
            } else { value = cliText("Unavailable") }
            return "    \(localizedLabel): \(value)"
        }
    }

    private func portLines(_ ports: [Susuwatari.Port]?) -> [String] {
        guard let ports else { return [cliText("Port data unavailable")] }
        return ports.flatMap { port in
            ["", "\(port.id) · \(shown(port.statusLabel)) · \(shown(port.transportLabel))"] +
                port.detailSections.flatMap { hardwareLines($0) }
        }
    }

    private var displayLines: [String] {
        var lines = ["", cliText("Displays")]
        for screen in snapshot.displays.screens ?? [] {
            let title = screen.builtIn && screen.title == "Built-in display" ? cliText("Built-in display") : screen.title
            lines += hardwareLines(screen.section, title: title + (screen.main ? cliText(" · Main") : ""))
        }
        for route in snapshot.displays.unassignedRoutes ?? [] {
            lines += hardwareLines(HardwareSection(route.unmatchedTitle, route.fields))
        }
        if snapshot.displays.screens == nil { lines.append("  " + cliText("Display modes unavailable")) }
        return lines
    }

    func inspect(_ group: CLIOptions.Inspection) throws -> String {
        let ports = snapshot.ports?.filter { port in
            switch group {
            case .ports: true
            case .cables: port.kind.acceptsCable && port.connected == true
            case .cards: port.kind == .sdxc
            case .displays: port.kind == .hdmi
            }
        }
        let displayLinks = group == .cables ? snapshot.displays.hdmiCableSections : []
        if options.json {
            struct Result: Encodable {
                let capturedAt: Date
                let ports: [Susuwatari.Port]?
                let displays: DisplayInventory?
                let hdmiConnections: [HardwareSection]?
            }
            return try CLIJSON.encode(Result(capturedAt: snapshot.capturedAt, ports: ports,
                displays: group == .displays ? snapshot.displays : nil,
                hdmiConnections: group == .cables ? displayLinks : nil), pretty: true)
        }
        var lines = [header] + portLines(ports)
        if group == .displays { lines += displayLines }
        lines += displayLinks.flatMap { hardwareLines($0) }
        if lines.count == 1 { lines.append(cliText(group == .cards ? "No SDXC reader reported" : "None reported")) }
        return lines.map(CLITerminal.clean).joined(separator: "\n")
    }

    var fullReport: String {
        func field(_ label: String, _ value: String?, indent: String = "") -> String {
            indent + shown(label) + ": " + shown(value ?? "Unavailable")
        }
        var lines = [header,
                     cliText("macOS {0} · {1} logical CPUs · {2} memory", snapshot.macOS, String(snapshot.logicalCPUCount), snapshot.memoryLabel),
                     field("Thermal state", snapshot.thermalState),
                     field("Power source", snapshot.power?.source?.rawValue),
                     field("Battery", snapshot.power?.batteryPercent.map { "\($0)%" }),
                     field("Charging", snapshot.power?.isCharging.map { $0 ? "Yes" : "No" }),
                     field("Adapter rating", snapshot.power?.adapterWatts.map { "\($0) W" }),
                     "", cliText("System monitoring")]
        lines += metrics.map { "  \(shown($0.name)): \($0.text)" }
        lines.append(field("Memory pressure", snapshot.system.memoryPressure, indent: "  "))
        lines.append(field("Silicon sampling", snapshot.silicon.status, indent: "  "))
        lines.append(field("Swap capacity", Metric.Unit.bytes.formatted(snapshot.system.swapTotalBytes.map { Double($0) }), indent: "  "))
        lines.append(field("Startup volume capacity", Metric.Unit.bytes.formatted(snapshot.system.diskTotalBytes.map { Double($0) }), indent: "  "))
        for section in ["SMC temperature", "SMC power", "SMC voltage"] {
            let sensors = availableMetrics.filter { $0.section == section }
            guard let unit = sensors.first?.unit else { continue }
            let values = sensors.compactMap(\.value).filter(\.isFinite)
            let range = values.min().flatMap { minimum in values.max().map { unit.formatted(minimum) + "–" + unit.formatted($0) } }
            let summary = cliText("{0}: {1}/{2} readable", shown(section), String(values.count), String(sensors.count))
            lines.append("  " + summary + (range.map { " · " + cliText("range {0}", $0) } ?? ""))
        }
        lines.append("  " + cliText("Use --list-metrics and --metrics ID,ID to inspect individual sensors; --json includes every reading."))
        lines += processLines(width: nil)
        lines += portLines(snapshot.ports)
        lines += ["", cliText("Power")]
        lines += snapshot.power.map { $0.detailSections.flatMap { hardwareLines($0) } } ?? ["  " + cliText("Unavailable")]
        lines += displayLines
        for device in snapshot.usbDevices ?? [] {
            lines.append("USB · VID \(device.vendorHex ?? "—") · PID \(device.productHex ?? "—") · \(cliText("Class")) \(device.classHex ?? "—")")
        }
        let report = lines.map(CLITerminal.clean).joined(separator: "\n")
        return report + "\n\n" + CLITerminal.cleanMultiline(topologyText)
    }

    private var topologyText: String {
        guard let tree = snapshot.topology else { return cliText("USB topology unavailable") }
        if CLIText.catalog.language == .english { return tree.textReport }
        var lines = [cliText("MakkuroScope USB topology"), shown(tree.observationSummary),
                     cliText("{0} devices · {1} idle enumerated USB bus ports", String(tree.devices.count), String(tree.idlePortCount)), ""]
        func visit(_ node: USBTopologyNode, depth: Int) {
            lines.append(String(repeating: "  ", count: depth) + "\(shown(node.kind.rawValue)): \(node.kind == .port ? shown(node.name) : node.name) [\(shown(node.speedLabel))] (\(node.id))")
            node.children.forEach { visit($0, depth: depth + 1) }
        }
        tree.nodes.forEach { visit($0, depth: 0) }
        lines += tree.findings.map { cliText("THEORETICAL {0}: {1}", $0.nodeID, shown($0.message)) }
        return lines.joined(separator: "\n")
    }

    func dashboard(width: Int, height: Int) -> String {
        var lines = [header, cliText("Every {0}s · Ctrl-C to stop · — unavailable", String(options.interval))]
        let columns = max(1, width / 32)
        for start in stride(from: 0, to: metrics.count, by: columns) {
            let row = metrics[start..<min(start + columns, metrics.count)]
            lines.append(row.map {
                let value = "\(shown($0.shortName))  \($0.text)"
                return CLITerminal.padded(CLITerminal.clipped(value, to: max(1, width / columns - 1)), to: width / columns, leading: false)
            }.joined())
        }
        lines.append(cliText("Pressure {0} · Thermal {1}", shown(snapshot.system.memoryPressure ?? "—"), shown(snapshot.thermalState ?? "—")))
        lines.append(cliText("Power {0} · Silicon {1}", shown(snapshot.power?.source?.rawValue ?? "—"), shown(snapshot.silicon.status)))
        for port in snapshot.ports ?? [] {
            lines.append("\(port.id)  \(shown(port.statusLabel)) · \(shown(port.transportLabel))")
        }
        lines += processLines(width: width)
        // Keep the last terminal row free so a newline cannot scroll the frame.
        let budget = max(1, height - 1)
        if lines.count > budget {
            let hidden = lines.count - max(0, budget - 1)
            lines = Array(lines.prefix(max(0, budget - 1))) + [cliText("… {0} more lines; use --metrics or --limit to focus", String(hidden))]
        }
        return lines.map { CLITerminal.clipped($0, to: max(1, width - 1)) }.joined(separator: "\n")
    }
}
