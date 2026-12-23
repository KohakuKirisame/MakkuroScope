// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Susuwatari
import Calcifer
import Dango

public struct Snapshot: Encodable, Sendable {
    public let capturedAt: Date
    public let macOS: String
    public let logicalCPUCount: Int
    public let physicalMemoryBytes: UInt64
    public let thermalState: String?
    public let power: Power?
    public let ports: [Susuwatari.Port]?
    public let usbDevices: [USBDevice]?

    public let displays: DisplayInventory
    public let topology: USBTopology?

    /// Inventory is rebuilt at startup, on hotplug, on connector transitions and on manual refresh.
    /// Power sampling does not repeatedly walk the USB tree or enumerate display modes.
    public static func capture(reusingInventoryFrom previous: Snapshot? = nil) -> Self {
        let captured = Date()
        let power = Power.capture()
        var roles: [String: String] = [:]
        for supply in power?.portPower ?? [] where supply.connected == true {
            roles[supply.portID] = supply.role
        }
        let ports = Susuwatari.Port.capture(powerRoles: roles)
        let topology: USBTopology?
        let displays: DisplayInventory
        if let previous, previous.ports?.map(PortSignature.init) == ports?.map(PortSignature.init) {
            topology = previous.topology?.samplingTraffic()
            displays = previous.displays
        } else {
            topology = USBTopology.capture()
            displays = DisplayInventory.capture()
        }
        let process = ProcessInfo.processInfo
        let version = process.operatingSystemVersion
        let thermal: String?
        switch process.thermalState {
        case .nominal: thermal = "Nominal"
        case .fair: thermal = "Fair"
        case .serious: thermal = "Serious"
        case .critical: thermal = "Critical"
        @unknown default: thermal = nil
        }
        return Self(
            capturedAt: captured,
            macOS: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            logicalCPUCount: process.processorCount,
            physicalMemoryBytes: process.physicalMemory,
            thermalState: thermal,
            power: power,
            ports: ports,
            usbDevices: topology?.devices,
            displays: displays,
            topology: topology
        )
    }

    public func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    public var memoryLabel: String {
        ByteCountFormatter.string(fromByteCount: Int64(physicalMemoryBytes), countStyle: .memory)
    }
}

private struct PortSignature: Equatable {
    let id: String
    let connected: Bool?
    let count: UInt64?
    let transports: [String]?
    let session: String?
    let rates: [Double?]
    init(_ port: Susuwatari.Port) {
        id = port.id
        connected = port.connected
        count = port.connectionCount
        transports = port.activeTransports
        session = port.sessionKey
        rates = port.links.map(\.negotiatedGbps)
    }
}
