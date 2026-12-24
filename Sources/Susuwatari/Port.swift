// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Accessory, display and card controllers report physical connector numbers.
/// Ethernet ordinals use the kernel interface unit plus one.
public struct Port: Encodable, Identifiable, Sendable {
    public enum Kind: String, Encodable, Sendable, CaseIterable {
        case usbC = "USB-C", magSafe = "MagSafe", hdmi = "HDMI", sdxc = "SDXC", ethernet = "Ethernet"

        public var usesAccessoryManager: Bool { self == .usbC || self == .magSafe }
        public var acceptsCable: Bool { self != .sdxc }
    }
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
    public let hdmi: HDMIInspection?
    public let sdCard: SDCardInspection?
    public let ethernet: EthernetInspection?
    public internal(set) var traffic: PortTraffic?
    public package(set) var usbUplink: USBUplink?
    enum CodingKeys: String, CodingKey {
        case kind, number, connected, activeTransports, connectionCount, overcurrentCount, connection, cable, links, health, diagnostics
        case hdmi, sdCard, ethernet, traffic, usbUplink
    }
    public var id: String { "\(kind.rawValue) \(number)" }

    public init(kind: Kind, number: Int, connected: Bool?, activeTransports: [String]?,
                connectionCount: UInt64?, overcurrentCount: UInt64?, connection: PortConnection? = nil,
                cable: PortCable? = nil, links: [PortLink] = [], health: PortHealth? = nil,
                diagnostics: [String] = [], sessionKey: String? = nil,
                hdmi: HDMIInspection? = nil, sdCard: SDCardInspection? = nil, ethernet: EthernetInspection? = nil) {
        self.kind = kind; self.number = number; self.connected = connected
        self.activeTransports = activeTransports; self.connectionCount = connectionCount
        self.overcurrentCount = overcurrentCount; self.connection = connection
        self.cable = cable; self.links = links; self.health = health; self.diagnostics = diagnostics; self.sessionKey = sessionKey
        self.hdmi = hdmi; self.sdCard = sdCard; self.ethernet = ethernet
    }
    package static func capture(powerRoles: [String: String], previous: [Port]? = nil) -> [Self]? {
        // These are independent inventories. A Mac can have a card slot or a wired
        // interface even when no accessory manager is published.
        let groups = [PortCollector.capture(powerRoles: powerRoles), HDMICollector.capture(),
                      SDCardCollector.capture(previous: previous), EthernetCollector.capture()]
        let result = groups.compactMap { $0 }.flatMap { $0 }
        return result.isEmpty && groups.contains(where: { $0 == nil }) ? nil : result
    }
    public var statusLabel: String {
        guard let connected else { return "Unknown" }
        switch kind {
        case .sdxc: return connected ? "Card inserted" : "Empty slot"
        case .ethernet: return connected ? "Link up" : "Link down"
        default: return connected ? "Connected" : "Disconnected"
        }
    }
    public var transportLabel: String {
        guard let activeTransports else { return "Unavailable" }
        return activeTransports.isEmpty ? "None active" : activeTransports.joined(separator: ", ")
    }
    public var detailSections: [HardwareSection] {
        var connector = [HardwareField("Status", statusLabel), HardwareField("Active transports", transportLabel)]
        if kind.usesAccessoryManager || connectionCount != nil {
            connector.append(HardwareField("Connections (reported total)", connectionCount.map(String.init)))
        }
        if kind.usesAccessoryManager {
            connector.append(HardwareField("Overcurrent events (reported total)", overcurrentCount.map(String.init)))
        }
        var result = ethernet == nil ? [HardwareSection("Connector", connector)] : []
        if let hdmi { result += hdmi.sections }
        if let sdCard { result += sdCard.sections }
        if let ethernet { result += ethernet.sections }
        if let usbUplink { result.append(usbUplink.section) }
        if let traffic { result.append(traffic.section) }
        if let connection { result.append(HardwareSection("HPM / CC / USB-PD", connection.fields)) }
        if let cable { result.append(HardwareSection("Cable declaration / E-marker", cable.fields)) }
        if kind.usesAccessoryManager {
            for link in links { result.append(HardwareSection(link.protocolName, link.fields)) }
        }
        if let health { result.append(HardwareSection("Health and pin configuration", health.fields)) }
        if let rows = health?.controllerCounters, !rows.isEmpty {
            result.append(HardwareSection("PD controller totals · inferred association", rows))
        }
        if kind.usesAccessoryManager || !diagnostics.isEmpty {
            result.append(HardwareSection("Diagnostics", diagnostics.isEmpty
                ? [HardwareField("Result", "No issue established by available readings")]
                : diagnostics.enumerated().map { HardwareField("Finding \($0.offset + 1)", $0.element) }))
        }
        return result
    }
}
