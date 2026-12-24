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
    public let system: SystemReport
    public let silicon: SiliconReport
    public let sensors: [SensorReading]?
    public private(set) var processes: [ProcessReading]?
    public let power: Power?
    public let ports: [Susuwatari.Port]?
    public let usbDevices: [USBDevice]?

    public let displays: DisplayInventory
    public let topology: USBTopology?

    /// Inventory is rebuilt at startup, on hotplug, on connector transitions and on manual refresh.
    /// Power sampling does not repeatedly walk the USB tree or enumerate display modes.
    fileprivate static func assemble(at captured: Date, system: SystemReport, silicon: SiliconReport,
                                     sensors: [SensorReading]?, processes: [ProcessReading]?,
                                     power: Power?, ports: [Susuwatari.Port]?, previous: Snapshot?,
                                     expectedInterval: TimeInterval) -> Self {
        let topology: USBTopology?
        let displays: DisplayInventory
        if let previous, previous.ports?.map(PortSignature.init) == ports?.map(PortSignature.init) {
            topology = previous.topology?.samplingTraffic(expectedInterval: expectedInterval)
            displays = previous.displays
        } else {
            topology = USBTopology.capture()
            displays = DisplayInventory.capture()
        }
        let inspected = ports?.map { port in
            guard let entry = port.ethernet?.usbDeviceEntryID else { return port }
            var linked = port
            linked.usbUplink = topology?.uplink(for: entry, ethernetGbps: port.ethernet?.negotiatedGbps)
            return linked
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
            system: system, silicon: silicon, sensors: sensors, processes: processes,
            power: power,
            ports: inspected,
            usbDevices: topology?.devices,
            displays: displays,
            topology: topology
        )
    }

    public func projecting(processes: [ProcessReading]?) -> Self {
        var copy = self
        copy.processes = processes
        return copy
    }

    public func json(includingProcesses: Bool = false) throws -> String {
        let copy = projecting(processes: includingProcesses ? processes : nil)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(copy), as: UTF8.self)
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
    let displayRate: String?
    let displayLanes: Int?
    let sinks: Int?
    init(_ port: Susuwatari.Port) {
        id = port.id
        connected = port.connected
        count = port.connectionCount
        transports = port.activeTransports
        session = port.sessionKey
        rates = port.links.map(\.negotiatedGbps)
        displayRate = port.hdmi?.bridge?.rate
        displayLanes = port.hdmi?.bridge?.lanes
        sinks = port.hdmi?.bridge?.sinks
    }
}

/// Owns every native handle and baseline for a single monitoring session.
/// A new instance after sleep prevents deltas from spanning the sleep interval.
public actor SnapshotSampler {
    private lazy var silicon = SiliconSampler()
    private lazy var system = SystemSampler()
    private lazy var environment = SensorSampler()
    private var processes: ProcessSampler?
    private var previous: Snapshot?

    private let pollInventory: Bool
    private var membership: InventoryMembership?

    /// The window receives hardware notifications. Terminal sessions sample membership instead.
    public init(pollInventory: Bool = true) { self.pollInventory = pollInventory }

    public func capture(inventory: Bool = false, includeProcesses: Bool = false, sensorKeys: Set<String>? = nil,
                        expectedInterval: TimeInterval = SamplingInterval.standard) -> Snapshot {
        autoreleasepool {
            read(inventory: inventory, includeProcesses: includeProcesses, sensorKeys: sensorKeys, expectedInterval: expectedInterval)
        }
    }

    private func read(inventory: Bool, includeProcesses: Bool, sensorKeys: Set<String>?,
                      expectedInterval: TimeInterval) -> Snapshot {
        let date = Date()
        let env = environment.sample(keys: sensorKeys)
        let chip = silicon.sample()
        let resources = system.sample()
        if includeProcesses {
            if processes == nil { processes = ProcessSampler() }
        } else {
            processes = nil
        }
        let members = pollInventory ? InventoryMembership.current() : nil
        let needsInventory = inventory || (pollInventory && (members == nil || members != membership))
        membership = members
        var roles: [String: String] = [:]
        for supply in env.power?.portPower ?? [] where supply.connected == true {
            roles[supply.portID] = supply.role
        }
        let ports = Susuwatari.Port.capture(powerRoles: roles, previous: needsInventory ? nil : previous?.ports).map {
            system.matchingTraffic($0, previous: previous?.ports ?? [])
        }
        let next = Snapshot.assemble(at: date, system: resources, silicon: chip, sensors: env.sensors,
                                     processes: processes?.sample(), power: env.power,
                                     ports: ports, previous: needsInventory ? nil : previous, expectedInterval: expectedInterval)
        previous = next
        return next
    }
}
