// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import Susuwatari
import Calcifer
import Dango

/// The recorder uses an allowlist, independent of the richer snapshot export.
public struct HistoryFrame: Codable, Sendable {
    public struct Reading: Codable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let unit: String
        public let value: Double
        public let portID: String?
        public let deviceID: String?

        public init(id: String, name: String, unit: String, value: Double,
                    portID: String? = nil, deviceID: String? = nil) {
            self.id = id
            self.name = name
            self.unit = unit
            self.value = value
            self.portID = portID
            self.deviceID = deviceID
        }

        public var display: String {
            if let type = Metric.Unit(rawValue: unit) { return type.formatted(value) }
            return String(format: "%.3g", value) + " " + unit
        }
    }

    public struct Connector: Codable, Sendable, Identifiable {
        public let id: String
        public let connected: Bool?
        public let transports: [String]?
        public let role: String?
        public let cableType: String?
        public let liquidDetected: Bool?
        public let faults: [String: UInt64]
    }

    public struct Device: Codable, Sendable, Identifiable {
        public let id: String
        public let name: String
        public let portID: String?
        public let vendorID: UInt16?
        public let productID: UInt16?
    }

    public let time: Date
    /// Captured per frame because the interval can change mid-session. Older recordings used two seconds.
    public let expectedInterval: TimeInterval?
    public let thermalState: String?
    public let memoryPressure: String?
    public let powerSource: String?
    public let charging: Bool?
    public let ports: [Connector]?
    public let devices: [Device]?
    public let readings: [Reading]

    public init(time: Date, thermalState: String? = nil, memoryPressure: String? = nil,
                powerSource: String? = nil, charging: Bool? = nil, ports: [Connector]? = nil,
                devices: [Device]? = nil, readings: [Reading] = [], expectedInterval: TimeInterval? = nil) {
        self.time = time
        self.expectedInterval = expectedInterval
        self.thermalState = thermalState
        self.memoryPressure = memoryPressure
        self.powerSource = powerSource
        self.charging = charging
        self.ports = ports
        self.devices = devices
        self.readings = readings
    }

    public init(snapshot: Snapshot, pinned: Set<String> = [], expectedInterval: TimeInterval = SamplingInterval.standard) {
        var series: [Reading] = []
        func add(_ id: String, _ name: String, _ unit: String, _ value: Double?,
                 port: String? = nil, device: String? = nil) {
            guard let value, value.isFinite else { return }
            series.append(Reading(id: id, name: name, unit: unit, value: value, portID: port, deviceID: device))
        }
        let ports = snapshot.ports?.map { port -> Connector in
            var counters = port.health?.rootFaults ?? [:]
            counters["overcurrent"] = port.overcurrentCount
            counters["errors"] = port.health?.errorCount
            counters["resets"] = port.health?.resetCount
            counters["unexpectedDisconnects"] = port.health?.unexpectedDisconnectCount
            for link in port.links where link.active == true {
                let key = "link." + port.id + "." + link.protocolName
                let name = port.id + " · " + link.protocolName
                add(key, name, "Gb/s", link.negotiatedGbps, port: port.id)
                add(key + ".rx", name + " RX", "Gb/s", link.receiveGbps, port: port.id)
            }
            return Connector(id: port.id, connected: port.connected, transports: port.activeTransports,
                             role: port.connection?.powerRole, cableType: port.cable?.productType,
                             liquidDetected: port.health?.liquidDetected, faults: counters)
        }
        let devices = snapshot.topology?.flattenedNodes.compactMap { node -> Device? in
            guard let device = node.device else { return nil }
            let port = node.physicalPort.map { "USB-C \($0)" }
            add("usb.speed." + node.id, node.name + " · negotiated", "Mb/s", node.speedMbps, port: port, device: node.id)
            if let samples = snapshot.topology?.storageTraffic[node.id], !samples.isEmpty {
                add("usb.read." + node.id, node.name + " · read", "MB/s", samples.reduce(0) { $0 + $1.readMBps },
                    port: port, device: node.id)
                add("usb.write." + node.id, node.name + " · write", "MB/s", samples.reduce(0) { $0 + $1.writeMBps },
                    port: port, device: node.id)
            }
            return Device(id: node.id, name: node.name, portID: port, vendorID: device.vendorID, productID: device.productID)
        }
        var channelPorts: [String: String] = [:]
        for port in snapshot.ports ?? [] {
            for metric in port.trafficMetrics { channelPorts[metric.id] = port.id }
        }
        for supply in snapshot.power?.portPower ?? [] {
            let code = supply.portID.replacingOccurrences(of: " ", with: "-")
            for direction in ["input", "output"] { channelPorts["power.port-\(code)-\(direction)"] = supply.portID }
            add("contract." + code, supply.portID + " · PD contract limit", "W",
                supply.selectedContract?.watts, port: supply.portID)
        }
        for metric in snapshot.metrics {
            if metric.id.hasPrefix("smc.") && !pinned.contains(metric.id) &&
                metric.unit != .fans && metric.id != "smc.TB0T" { continue }
            add(metric.id, metric.name, metric.unit.rawValue, metric.value, port: channelPorts[metric.id])
        }
        for (prefix, name) in [("Tp", "CPU family"), ("Tg", "GPU family"), ("Tm", "Tm family"), ("Te", "Te family")] {
            let temperatures = snapshot.sensors?.filter { $0.kind == .temperature && $0.key.hasPrefix(prefix) }
            add("peak." + prefix, name + " · sensor peak", "°C", temperatures?.compactMap(\.value).max())
        }
        self.init(time: snapshot.capturedAt, thermalState: snapshot.thermalState,
                  memoryPressure: snapshot.system.memoryPressure, powerSource: snapshot.power?.source?.rawValue,
                  charging: snapshot.power?.isCharging, ports: ports, devices: devices, readings: series,
                  expectedInterval: expectedInterval)
    }

    public func continuesSeries(after previous: Date, boundaries: [Date]) -> Bool {
        let elapsed = time.timeIntervalSince(previous)
        return elapsed > 0 && elapsed <= SamplingInterval.maximumGap(for: expectedInterval ?? SamplingInterval.standard)
            && !boundaries.contains { $0 > previous && $0 <= time }
    }

    public var context: [String: String] {
        var fields = ["Thermal state": thermalState, "Memory pressure": memoryPressure, "Source": powerSource,
                      "Charging": charging.map { $0 ? "Yes" : "No" }].compactMapValues { $0 }
        for port in ports ?? [] {
            fields[port.id] = port.connected.map { $0 ? "Connected" : "Disconnected" }
            fields[port.id + " · protocols"] = port.transports.map { $0.isEmpty ? "None" : $0.joined(separator: ", ") }
            fields[port.id + " · role"] = port.role
            fields[port.id + " · cable"] = port.cableType
            fields[port.id + " · liquid detected"] = port.liquidDetected.map { $0 ? "Yes" : "No" }
            for (counter, value) in port.faults { fields[port.id + " · " + counter] = String(value) }
        }
        if let devices { fields["USB devices"] = devices.isEmpty ? "None" : devices.map(\.name).joined(separator: ", ") }
        return fields
    }

    public func state() -> [String: String] {
        var fields = context
        for reading in readings {
            let label = reading.deviceID.map { reading.name + " · " + $0 } ?? reading.name
            fields[label] = reading.display
        }
        return fields
    }
}
