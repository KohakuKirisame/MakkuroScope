// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import Susuwatari
import Calcifer
import Dango

/// A value-only input for deterministic replay and synthetic tests. Nil inventories
/// mean unavailable; empty inventories mean a successful enumeration of no members.
public struct DiagnosticObservation: Sendable {
    public let time: Date
    public let ports: [DiagnosticPortReading]?
    public let devices: [DiagnosticDeviceReading]?
    public let powerSource: String?
    public let inputPortID: String?
    public let contracts: [DiagnosticContractReading]?
    public let power: [DiagnosticPowerReading]?
    public let temperatures: [DiagnosticTemperatureReading]?
    public let thermalState: String?

    public init(time: Date, ports: [DiagnosticPortReading]? = nil, devices: [DiagnosticDeviceReading]? = nil,
                powerSource: String? = nil, inputPortID: String? = nil,
                contracts: [DiagnosticContractReading]? = nil, power: [DiagnosticPowerReading]? = nil,
                temperatures: [DiagnosticTemperatureReading]? = nil, thermalState: String? = nil) {
        self.time = time; self.ports = ports; self.devices = devices; self.powerSource = powerSource
        self.inputPortID = inputPortID; self.contracts = contracts; self.power = power
        self.temperatures = temperatures; self.thermalState = thermalState
    }

    public init(_ snapshot: Snapshot) {
        let supplies = snapshot.power?.portPower ?? []
        var readings = snapshot.sensors?.filter { $0.kind == .temperature }.map {
            DiagnosticTemperatureReading(metricID: $0.id, name: $0.name + " · " + $0.key,
                                         celsius: $0.value, isBattery: $0.key == "TB0T")
        }
        if let battery = snapshot.power?.battery?.temperatureCelsius,
           !(readings ?? []).contains(where: { $0.metricID == "smc.TB0T" }) {
            if readings == nil { readings = [] }
            readings?.append(.init(metricID: "smc.TB0T", name: "Battery · TB0T", celsius: battery, isBattery: true))
        }
        self.init(time: snapshot.capturedAt, ports: snapshot.ports?.map { port in
            var counters = port.health?.rootFaults ?? [:]
            counters["errors"] = port.health?.errorCount
            counters["resets"] = port.health?.resetCount
            counters["unexpected-disconnects"] = port.health?.unexpectedDisconnectCount
            counters["overcurrent"] = port.overcurrentCount
            return DiagnosticPortReading(id: port.id, connected: port.connected,
                sessionID: port.sessionKey, protocols: port.activeTransports,
                links: port.links.map { .init(name: $0.protocolName, active: $0.active,
                    transmitGbps: $0.negotiatedGbps, receiveGbps: $0.receiveGbps) }, counters: counters, kind: port.kind)
        }, devices: snapshot.topology?.flattenedNodes.filter { $0.device != nil }.map { node in
            DiagnosticDeviceReading(id: node.id, name: node.name,
                portID: node.physicalPort.map { "USB-C \($0)" },
                modelID: node.device.flatMap { device in
                    guard let vendor = device.vendorHex, let product = device.productHex else { return nil }
                    return vendor + ":" + product
                },
                negotiatedGbps: node.speedMbps.map { $0 / 1_000 })
        }, powerSource: snapshot.power?.source?.rawValue, inputPortID: snapshot.power?.soleInputPortID,
        contracts: snapshot.power.map { _ in supplies.flatMap { port in
            [("selected", port.selectedContract), ("controller", port.controllerContract)].compactMap { key, contract in
                contract.map { DiagnosticContractReading(portID: port.portID, kind: key,
                    source: $0.source, volts: $0.volts, amps: $0.amps, watts: $0.watts) }
            }
        } }, power: snapshot.power.map(Self.powerReadings), temperatures: readings, thermalState: snapshot.thermalState)
    }

    static func powerReadings(_ power: Power) -> [DiagnosticPowerReading] {
        let supplies = power.portPower
        // The attributed input channel duplicates system-input. Keep the direct
        // meter once and attach its explicitly established connector association.
        return power.channels.filter { $0.id == "system-input" || !$0.id.hasSuffix("-input") }.map { channel in
            let portID = channel.id == "system-input" ? power.soleInputPortID :
                supplies.first(where: { $0.output?.id == channel.id })?.portID
            // A sink PDO is an input contract. The same connector's output rail
            // can read zero while the Mac is receiving power.
            let fixed = channel.id == "system-input" ? portID.flatMap { id in
                supplies.first { $0.portID == id }?.fixedContractVolts
            } : nil
            return DiagnosticPowerReading(metricID: "power." + channel.id.replacingOccurrences(of: " ", with: "-"),
                name: channel.title, portID: portID, watts: channel.watts,
                volts: channel.volts, fixedContractVolts: fixed,
                voltageMetricID: channel.id == "system-input" ? "smc.VD0R" : nil)
        }
    }
}

public struct DiagnosticPortReading: Sendable {
    public let id: String
    public let kind: Susuwatari.Port.Kind?
    public let connected: Bool?
    /// Local continuity token, deliberately absent from event output.
    public let sessionID: String?
    public let protocols: [String]?
    public let links: [DiagnosticLinkReading]
    /// Individually named cumulative counters. HS/SS roots stay separate.
    public let counters: [String: UInt64]

    public init(id: String, connected: Bool?, sessionID: String? = nil, protocols: [String]? = nil,
                links: [DiagnosticLinkReading] = [], counters: [String: UInt64] = [:], kind: Susuwatari.Port.Kind? = nil) {
        self.kind = kind
        self.id = id; self.connected = connected; self.sessionID = sessionID
        self.protocols = protocols; self.links = links; self.counters = counters
    }
}

public struct DiagnosticLinkReading: Sendable {
    public let name: String
    public let active: Bool?
    public let transmitGbps: Double?
    public let receiveGbps: Double?

    public init(name: String, active: Bool?, transmitGbps: Double?, receiveGbps: Double? = nil) {
        self.name = name; self.active = active; self.transmitGbps = transmitGbps; self.receiveGbps = receiveGbps
    }
}

public struct DiagnosticDeviceReading: Sendable {
    public let id: String
    public let name: String
    public let portID: String?
    public let modelID: String?
    public let negotiatedGbps: Double?

    public init(id: String, name: String, portID: String? = nil, modelID: String? = nil, negotiatedGbps: Double? = nil) {
        self.id = id; self.name = name; self.portID = portID; self.modelID = modelID; self.negotiatedGbps = negotiatedGbps
    }
}

public struct DiagnosticContractReading: Sendable {
    public let portID: String
    /// Selected registry PDO and controller-reported limit are independent series.
    public let kind: String
    public let source: String
    public let volts: Double?
    public let amps: Double?
    public let watts: Double?
    var id: String { portID + "/" + kind }

    public init(portID: String, kind: String, source: String, volts: Double?, amps: Double?, watts: Double?) {
        self.portID = portID; self.kind = kind; self.source = source
        self.volts = volts; self.amps = amps; self.watts = watts
    }
}

public struct DiagnosticPowerReading: Sendable {
    public let metricID: String
    public let name: String
    public let portID: String?
    public let watts: Double?
    public let volts: Double?
    /// An explicitly selected fixed-voltage PDO, never an adapter rating.
    public let fixedContractVolts: Double?
    public let voltageMetricID: String?

    public init(metricID: String, name: String, portID: String? = nil, watts: Double?,
                volts: Double? = nil, fixedContractVolts: Double? = nil, voltageMetricID: String? = nil) {
        self.metricID = metricID; self.name = name; self.portID = portID
        self.watts = watts; self.volts = volts; self.fixedContractVolts = fixedContractVolts
        self.voltageMetricID = voltageMetricID
    }
}

public struct DiagnosticTemperatureReading: Sendable {
    public let metricID: String
    public let name: String
    public let celsius: Double?
    public let isBattery: Bool

    public init(metricID: String, name: String, celsius: Double?, isBattery: Bool = false) {
        self.metricID = metricID; self.name = name; self.celsius = celsius; self.isBattery = isBattery
    }
}
