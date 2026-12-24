// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Susuwatari

public struct USBTopologyNode: Encodable, Sendable, Identifiable {
    public enum Kind: String, Encodable, Sendable { case controller, port, hub, dock, adapter, device }
    public let id: String
    public let name: String
    public let kind: Kind
    public let registryClass: String
    public let physicalPort: Int?
    public let portNumber: Int?
    public let device: USBDevice?
    public let speedMbps: Double?
    public let allocatedMilliamps: Int?
    public let budgetMilliamps: Int?
    public let descriptors: [String: String]
    public let classificationEvidence: String
    public var children: [Self]

    public init(id: String, name: String, kind: Kind, registryClass: String = "", physicalPort: Int? = nil,
                portNumber: Int? = nil, device: USBDevice? = nil, speedMbps: Double? = nil,
                allocatedMilliamps: Int? = nil, budgetMilliamps: Int? = nil,
                descriptors: [String: String] = [:], classificationEvidence: String = "Registry class", children: [Self] = []) {
        self.id = id; self.name = name; self.kind = kind; self.registryClass = registryClass
        self.physicalPort = physicalPort; self.portNumber = portNumber; self.device = device
        self.speedMbps = speedMbps; self.allocatedMilliamps = allocatedMilliamps; self.budgetMilliamps = budgetMilliamps
        self.descriptors = descriptors; self.classificationEvidence = classificationEvidence; self.children = children
    }
    public var allNodes: [Self] { [self] + children.flatMap(\.allNodes) }
    public var speedLabel: String {
        guard let speedMbps else { return "Speed unavailable" }
        return speedMbps >= 1_000 ? "\(speedMbps / 1_000, specifier: "%g") Gb/s" : "\(speedMbps, specifier: "%g") Mb/s"
    }
    public var aliasKey: String { id + "/" + (device?.vendorHex ?? "") + ":" + (device?.productHex ?? "") }
    public var information: String {
        var lines = [name, "Type: \(kind.rawValue) — \(classificationEvidence)", "Registry class: \(registryClass)", "Route: \(id)", "Negotiated: \(speedLabel)"]
        if let physicalPort { lines.append("Physical USB-C port: \(physicalPort)") }
        if let portNumber { lines.append("USB bus port: \(portNumber)") }
        if let allocatedMilliamps { lines.append("Reported allocation: \(allocatedMilliamps) mA (not measured draw)") }
        if let budgetMilliamps { lines.append("Reported awake budget: \(budgetMilliamps) mA") }
        lines += descriptors.keys.sorted().map { "\($0): \(descriptors[$0]!)" }
        return lines.joined(separator: "\n")
    }
}

public struct USBTopologyFinding: Encodable, Sendable, Identifiable {
    public let nodeID: String
    public let code: String
    public let message: String
    public var id: String { nodeID + ":" + code }
    public let evidence: String
}

public struct USBTopology: Encodable, Sendable {
    var driverRoutes: [UInt64: String] = [:]
    // Ephemeral join keys, excluded from every exported tree.
    var deviceRoutes: [UInt64: String] = [:]
    var baseline: [UInt64: DiskCounters] = [:]
    public internal(set) var storageTraffic: [String: [StorageTraffic]] = [:]
    public let nodes: [USBTopologyNode]
    public let capturedAt: Date
    public init(nodes: [USBTopologyNode], capturedAt: Date = Date()) { self.nodes = nodes; self.capturedAt = capturedAt }
    public var devices: [USBDevice] { flattenedNodes.compactMap(\.device) }
    private enum CodingKeys: String, CodingKey { case nodes, capturedAt, findings, idleBusPortCount, congestionStatus, storageTraffic }
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(nodes, forKey: .nodes)
        try values.encode(capturedAt, forKey: .capturedAt)
        try values.encode(findings, forKey: .findings)
        try values.encode(idlePortCount, forKey: .idleBusPortCount)
        try values.encode(observationSummary, forKey: .congestionStatus)
        try values.encode(storageTraffic, forKey: .storageTraffic)
    }
    public var flattenedNodes: [USBTopologyNode] { nodes.flatMap(\.allNodes) }
    package func uplink(for deviceEntryID: UInt64, ethernetGbps: Double?) -> USBUplink? {
        guard let route = deviceRoutes[deviceEntryID] else { return nil }
        let path = flattenedNodes.filter { $0.device != nil && ($0.id == route || route.hasPrefix($0.id + "/")) }
        guard let adapter = path.first(where: { $0.id == route }) else { return nil }
        return USBUplink(connector: adapter.physicalPort.map { "USB-C \($0)" },
                         adapterMbps: adapter.speedMbps, lowestReportedMbps: path.compactMap(\.speedMbps).min(),
                         ethernetGbps: ethernetGbps)
    }
    public var idlePortCount: Int { flattenedNodes.filter { $0.kind == .port && $0.children.isEmpty }.count }
    public var findings: [USBTopologyFinding] {
        var result: [USBTopologyFinding] = []
        func inspect(_ node: USBTopologyNode, upstream: Double?, hubDepth: Int) {
            let depth = hubDepth + (node.device?.deviceClass == 9 ? 1 : 0)
            func add(_ code: String, _ message: String) {
                result.append(.init(nodeID: node.id, code: code, message: message, evidence: "Theoretical risk from the reported topology"))
            }
            if let speed = node.speedMbps, let upstream, speed > upstream {
                add("upstream", "Upstream link limits this route to \(upstream) Mb/s.")
            }
            let firstDevices = node.children.flatMap { child -> [USBTopologyNode] in
                child.kind == .port ? child.children : [child]
            }
            if let speed = node.speedMbps, firstDevices.count > 1 {
                let capacities = firstDevices.compactMap(\.speedMbps)
                if capacities.count == firstDevices.count && capacities.reduce(0, +) > speed {
                    add("shared", "Downstream negotiated link rates exceed the shared \(speed) Mb/s uplink. Simultaneous traffic may contend.")
                }
            }
            if let budget = node.budgetMilliamps {
                let allocations = firstDevices.compactMap(\.allocatedMilliamps)
                if allocations.count == firstDevices.count && !allocations.isEmpty && allocations.reduce(0, +) > budget {
                    add("power", "Reported downstream allocations exceed the \(budget) mA awake port budget. Allocation is not measured current.")
                }
            }
            if depth > 5 && node.device?.deviceClass == 9 { add("depth", "More than five external hub tiers on this route.") }
            let next: Double? = [upstream, node.speedMbps].compactMap { $0 }.min()
            node.children.forEach { inspect($0, upstream: next, hubDepth: depth) }
        }
        nodes.forEach { inspect($0, upstream: nil, hubDepth: 0) }
        return result
    }
    public var textReport: String {
        var lines = ["MakkuroScope USB topology", observationSummary, "\(devices.count) devices · \(idlePortCount) idle enumerated USB bus ports", ""]
        func visit(_ node: USBTopologyNode, depth: Int) {
            lines.append(String(repeating: "  ", count: depth) + "\(node.kind.rawValue): \(node.name) [\(node.speedLabel)] (\(node.id))")
            node.children.forEach { visit($0, depth: depth + 1) }
        }
        nodes.forEach { visit($0, depth: 0) }
        lines += findings.map { "THEORETICAL \($0.nodeID): \($0.message)" }
        return lines.joined(separator: "\n")
    }
    public func jsonData() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }
    /// A complete vector graph, independent of UI zoom, selection and filters. No local aliases.
    public var svgDocument: String {
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var rows: [(USBTopologyNode, Int, Int?)] = []
        func append(_ node: USBTopologyNode, depth: Int, parent: Int?) {
            let index = rows.count; rows.append((node, depth, parent))
            node.children.forEach { append($0, depth: depth + 1, parent: index) }
        }
        nodes.forEach { append($0, depth: 0, parent: nil) }
        let cardWidth = max(740, rows.map { max($0.0.id.count + $0.0.speedLabel.count + 3, $0.0.name.count + 15) * 12 + 24 }.max() ?? 740)
        let width = max(900, (rows.map { $0.1 }.max() ?? 0) * 34 + cardWidth + 48)
        let height = max(160, rows.count * 72 + 100)
        var svg = ["<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(width)\" height=\"\(height)\" viewBox=\"0 0 \(width) \(height)\">", "<rect width=\"100%\" height=\"100%\" fill=\"#10191c\"/>", "<g font-family=\"system-ui,sans-serif\" fill=\"#e6f4f3\"><text x=\"24\" y=\"30\" font-size=\"20\">MakkuroScope · USB topology</text><text x=\"24\" y=\"52\" font-size=\"12\">Reported links and allocations. Local aliases excluded.</text>"]
        for (index, row) in rows.enumerated() {
            let x = 24 + row.1 * 34, y = 72 + index * 72
            if let parent = row.2 {
                let px = 24 + rows[parent].1 * 34 + 10, py = 72 + parent * 72 + 46
                svg.append("<path d=\"M \(px) \(py) V \(y + 23) H \(x)\" fill=\"none\" stroke=\"#4a777a\"/>")
            }
            svg.append("<rect x=\"\(x)\" y=\"\(y)\" width=\"\(cardWidth)\" height=\"54\" rx=\"8\" fill=\"#213b3f\"/><text x=\"\(x+12)\" y=\"\(y+22)\" font-size=\"14\">\(escape(row.0.kind.rawValue + ": " + row.0.name))</text><text x=\"\(x+12)\" y=\"\(y+42)\" font-size=\"11\">\(escape(row.0.id + " · " + row.0.speedLabel))</text>")
        }
        svg.append("</g></svg>"); return svg.joined(separator: "\n")
    }
}

private extension String.StringInterpolation {
    mutating func appendInterpolation(_ value: Double, specifier: String) { appendLiteral(String(format: specifier, value)) }
}
