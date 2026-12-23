// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Every association uses an explicitly reported connector kind and number.
public struct Port: Encodable, Identifiable, Sendable {
    public enum Kind: String, Encodable, Sendable { case usbC = "USB-C", magSafe = "MagSafe" }
    public let kind: Kind
    public let number: Int
    public let connected: Bool?
    public let activeTransports: [String]?
    public let connectionCount: UInt64?
    public let overcurrentCount: UInt64?
    public let connection: PortConnection?
    public let cable: PortCable?
    public let links: [PortLink]
    public let health: PortHealth?
    public let diagnostics: [String]
    public let sessionKey: String?
    enum CodingKeys: String, CodingKey {
        case kind, number, connected, activeTransports, connectionCount, overcurrentCount, connection, cable, links, health, diagnostics
    }
    public var id: String { "\(kind.rawValue) \(number)" }

    public init(kind: Kind, number: Int, connected: Bool?, activeTransports: [String]?,
                connectionCount: UInt64?, overcurrentCount: UInt64?, connection: PortConnection? = nil,
                cable: PortCable? = nil, links: [PortLink] = [], health: PortHealth? = nil,
                diagnostics: [String] = [], sessionKey: String? = nil) {
        self.kind = kind; self.number = number; self.connected = connected
        self.activeTransports = activeTransports; self.connectionCount = connectionCount
        self.overcurrentCount = overcurrentCount; self.connection = connection
        self.cable = cable; self.links = links; self.health = health; self.diagnostics = diagnostics; self.sessionKey = sessionKey
    }
    package static func capture(powerRoles: [String: String]) -> [Self]? {
        PortCollector.capture(powerRoles: powerRoles)
    }
    public var statusLabel: String { connected.map { $0 ? "Connected" : "Disconnected" } ?? "Unknown" }
    public var transportLabel: String {
        guard let activeTransports else { return "Unavailable" }
        return activeTransports.isEmpty ? "None active" : activeTransports.joined(separator: ", ")
    }
    public var detailSections: [HardwareSection] {
        var result = [HardwareSection("Connector", [HardwareField("Status", statusLabel),
            HardwareField("Active transports", transportLabel),
            HardwareField("Connections (reported total)", connectionCount.map(String.init)),
            HardwareField("Overcurrent events (reported total)", overcurrentCount.map(String.init))])]
        if let connection { result.append(HardwareSection("HPM / CC / USB-PD", connection.fields)) }
        if let cable { result.append(HardwareSection("Cable declaration / E-marker", cable.fields)) }
        for link in links { result.append(HardwareSection(link.protocolName, link.fields)) }
        if let health { result.append(HardwareSection("Health and pin configuration", health.fields)) }
        if let rows = health?.controllerCounters, !rows.isEmpty {
            result.append(HardwareSection("PD controller totals · inferred association", rows))
        }
        result.append(HardwareSection("Diagnostics", diagnostics.isEmpty
            ? [HardwareField("Result", "No issue established by available readings")]
            : diagnostics.enumerated().map { HardwareField("Finding \($0.offset + 1)", $0.element) }))
        return result
    }
}
