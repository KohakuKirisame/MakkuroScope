// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import Homura
import GriefSeed

/// A separate wire model: source records and user text are never encoded for sharing.
public struct DiagnoseReport: Codable, Sendable {
    public enum Source: String, Codable, Sendable { case diagnosis, session }
    public enum EnvironmentSource: String, Codable, Sendable { case recorded, sharing }
    public enum Transport: String, Codable, Sendable { case USB2, USB3, USB4, Thunderbolt, DisplayPort, HDMI, PCIe }
    public enum PowerRole: String, Codable, Sendable { case source, sink, dual }
    public enum CableType: String, Codable, Sendable { case active, passive }
    public enum FaultCode: String, Codable, Sendable, CaseIterable { case errors, resets, overcurrent, unexpectedDisconnects }
    public enum Category: String, Codable, Sendable { case disconnect, `protocol`, power, temperature, interface }
    public enum Confidence: String, Codable, Sendable { case low, medium, high }
    public enum MetricCode: String, Codable, Sendable {
        case linkTransmit, linkReceive, usbNegotiated, pdContract, batteryPower, systemInputPower
        case portInputPower, portOutputPower, cpuTemperature, gpuTemperature, batteryTemperature
        case cpuUse, gpuUse, memoryUse
    }
    public enum Unit: String, Codable, Sendable { case gbps = "Gb/s", watts = "W", celsius = "C", percent = "%" }
    public enum EventCode: String, Codable, Sendable {
        case portConnected = "port.connected", portDisconnected = "port.disconnected"
        case deviceConnected = "device.connected", deviceDisconnected = "device.disconnected"
        case protocolChanged = "protocol.changed", protocolDowngraded = "protocol.downgraded", protocolRate = "protocol.rate"
        case counterReset = "interface.counter-reset", interfaceDisconnect = "interface.disconnect", interfaceError = "interface.error"
        case overcurrent = "power.overcurrent", powerFluctuation = "power.fluctuation", voltage = "power.voltage"
        case powerSource = "power.source", powerContract = "power.contract"
        case temperatureHigh = "temperature.high", temperatureRise = "temperature.rise", thermalChanged = "thermal.changed"
        case sleep = "system.sleep", wake = "system.wake", gap = "observation.gap"
    }
    public struct Fault: Codable, Sendable { public let code: FaultCode; public let count: UInt64 }
    public struct Port: Codable, Sendable {
        public let index: Int
        public let connected: Bool?
        public let protocols: [Transport]?
        public let powerRole: PowerRole?
        public let cableType: CableType?
        public let liquidDetected: Bool?
        public let faults: [Fault]
    }
    public struct Device: Codable, Sendable {
        public let index: Int
        public let portIndex: Int?
        public let vendorID: Int?
        public let productID: Int?
    }
    public struct Metric: Codable, Sendable {
        public let code: MetricCode
        public let portIndex: Int?
        public let deviceIndex: Int?
        public let unit: Unit
        public let samples: Int
        public let min: Double
        public let max: Double
        public let mean: Double
    }
    public struct Event: Codable, Sendable { public let code: EventCode; public let count: Int }
    public struct Finding: Codable, Sendable {
        public let category: Category
        public let confidence: Confidence
        public let count: Int
    }

    public let schema: Int
    public let source: Source
    public let environmentSource: EnvironmentSource
    public var contribute: Bool
    public let model: String?
    public let chip: String?
    public let osVersion: String
    public let build: String?
    public let appVersion: String
    public let durationSeconds: Double
    public let sampleCount: Int
    public let ports: [Port]
    public let devices: [Device]
    public let metrics: [Metric]
    public let events: [Event]
    public let diagnoses: [Finding]

    public static let maximumBytes = 32_768
    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumBytes else { throw DiagnoseError.tooLarge }
        return data
    }

    private func validate() throws {
        func matches(_ value: String, _ pattern: String) -> Bool {
            value.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil
        }
        guard schema == 1,
              model.map({ matches($0, "(Mac|MacBookPro|MacBookAir|Macmini|MacPro|iMac|iMacPro|MacBook)[0-9]{1,2},[0-9]{1,2}") }) ?? true,
              chip.map({ matches($0, "Apple M[1-9][0-9]?( (Pro|Max|Ultra))?") }) ?? true,
              matches(osVersion, "[0-9]{1,2}\\.[0-9]{1,2}(\\.[0-9]{1,2})?"),
              build.map({ matches($0, "[0-9]{2}[A-Z][0-9]{1,5}[a-z]?") }) ?? true,
              matches(appVersion, "[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}") else { throw DiagnoseError.invalidEnvironment }
        guard durationSeconds.isFinite, (0...31_622_400).contains(durationSeconds),
              (0...10_000_000).contains(sampleCount), ports.count <= 16, devices.count <= 128,
              metrics.count <= 128, events.count <= 32, diagnoses.count <= 15 else { throw DiagnoseError.invalidSelection }
        let portIDs = Set(ports.map(\.index)), deviceIDs = Set(devices.map(\.index))
        guard portIDs.count == ports.count, deviceIDs.count == devices.count,
              ports.allSatisfy({ (1...16).contains($0.index) && ($0.protocols?.count ?? 0) <= 7 && $0.faults.count <= 4 &&
                  $0.faults.allSatisfy { $0.count <= 9_007_199_254_740_991 } }),
              devices.allSatisfy({ (1...128).contains($0.index) && ($0.portIndex.map { portIDs.contains($0) } ?? true) &&
                  ($0.vendorID.map { (0...65535).contains($0) } ?? true) && ($0.productID.map { (0...65535).contains($0) } ?? true) }),
              metrics.allSatisfy({ metric in
                  [metric.min, metric.max, metric.mean].allSatisfy { $0.isFinite && (-1_000_000...1_000_000).contains($0) } &&
                  metric.min <= metric.mean && metric.mean <= metric.max && (1...10_000_000).contains(metric.samples) &&
                  (metric.portIndex.map { portIDs.contains($0) } ?? true) && (metric.deviceIndex.map { deviceIDs.contains($0) } ?? true)
              }), events.allSatisfy({ (1...10_000_000).contains($0.count) }),
              diagnoses.allSatisfy({ (1...10_000_000).contains($0.count) }) else { throw DiagnoseError.invalidSelection }
    }
}

public enum DiagnoseError: Error, LocalizedError, Sendable {
    case invalidEnvironment, invalidSelection, tooLarge, emptySelection, invalidResponse, credentialsUnavailable, keychain(Int32)
    public var errorDescription: String? {
        switch self {
        case .invalidEnvironment: "The system or app version cannot be shared in the supported format."
        case .invalidSelection: "Choose a shorter recording interval with valid readings."
        case .tooLarge: "The report exceeds 32 KiB. Choose a shorter recording interval."
        case .emptySelection: "This selection has no supported diagnostic fields."
        case .invalidResponse: "The service returned an invalid response. Your management credential is retained."
        case .credentialsUnavailable: "The management credential is unavailable in Keychain."
        case .keychain(let status): "Keychain could not store or retrieve this report credential (\(status))."
        }
    }
}

public enum DiagnoseBuilder {
    public static func diagnosis(_ finding: Diagnosis, events: [DiagnosticEvent], context: MachineContext,
                                 appVersion: String, environmentSource: DiagnoseReport.EnvironmentSource = .sharing,
                                 frames: [HistoryFrame] = [], contribute: Bool = false) throws -> DiagnoseReport {
        try build(source: .diagnosis, environmentSource: environmentSource, context: context, appVersion: appVersion,
                  frames: frames.filter { abs($0.time.timeIntervalSince(finding.time)) <= 60 },
                  events: events.filter { finding.eventIDs.contains($0.id) }, findings: [finding],
                  duration: 0, contribute: contribute)
    }

    public static func session(_ slice: RecordingSlice, sharingContext: MachineContext, appVersion: String,
                               contribute: Bool = false) throws -> DiagnoseReport {
        let times = slice.frames.map(\.time) + slice.events.map(\.time) + slice.diagnoses.map(\.time)
        let duration = times.max().flatMap { end in times.min().map { end.timeIntervalSince($0) } } ?? 0
        return try build(source: .session, environmentSource: slice.session.context == nil ? .sharing : .recorded,
                         context: slice.session.context ?? sharingContext, appVersion: appVersion,
                         frames: slice.frames, events: slice.events, findings: slice.diagnoses,
                         duration: duration, contribute: contribute)
    }

    private static func build(source: DiagnoseReport.Source, environmentSource: DiagnoseReport.EnvironmentSource,
                              context: MachineContext, appVersion: String, frames: [HistoryFrame],
                              events: [DiagnosticEvent], findings: [Diagnosis], duration: Double,
                              contribute: Bool) throws -> DiagnoseReport {
        guard valid(context.osVersion, "[0-9]{1,2}\\.[0-9]{1,2}(\\.[0-9]{1,2})?"),
              valid(appVersion, "[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}") else { throw DiagnoseError.invalidEnvironment }
        guard duration.isFinite, (0...31_622_400).contains(duration), frames.count <= 10_000_000 else {
            throw DiagnoseError.invalidSelection
        }
        let ordered = frames.sorted { $0.time < $1.time }
        // IDs remain local lookup keys. Only consecutive report-local indexes cross the boundary.
        let portIDs = Set(ordered.flatMap { ($0.ports ?? []).map(\.id) }).sorted()
        let deviceIDs = Set(ordered.flatMap { ($0.devices ?? []).map(\.id) }).sorted()
        guard portIDs.count <= 16, deviceIDs.count <= 128 else { throw DiagnoseError.tooLarge }
        let portMap = Dictionary(uniqueKeysWithValues: portIDs.enumerated().map { ($0.element, $0.offset + 1) })
        let deviceMap = Dictionary(uniqueKeysWithValues: deviceIDs.enumerated().map { ($0.element, $0.offset + 1) })
        let ports = portIDs.compactMap { id -> DiagnoseReport.Port? in
            guard let item = ordered.reversed().lazy.compactMap({ $0.ports?.first { $0.id == id } }).first,
                  let index = portMap[id] else { return nil }
            let protocols = item.transports.flatMap { values -> [DiagnoseReport.Transport]? in
                let known = Array(Set(values.compactMap(transport))).sorted { $0.rawValue < $1.rawValue }
                return values.isEmpty || !known.isEmpty ? known : nil
            }
            let faults = DiagnoseReport.FaultCode.allCases.compactMap { code -> DiagnoseReport.Fault? in
                guard let count = item.faults[code.rawValue], count <= 9_007_199_254_740_991 else { return nil }
                return .init(code: code, count: count)
            }
            return .init(index: index, connected: item.connected, protocols: protocols,
                         powerRole: role(item.role), cableType: cable(item.cableType),
                         liquidDetected: item.liquidDetected, faults: faults)
        }
        let devices = deviceIDs.compactMap { id -> DiagnoseReport.Device? in
            guard let item = ordered.reversed().lazy.compactMap({ $0.devices?.first { $0.id == id } }).first,
                  let index = deviceMap[id] else { return nil }
            return .init(index: index, portIndex: item.portID.flatMap { portMap[$0] },
                         vendorID: item.vendorID.map(Int.init), productID: item.productID.map(Int.init))
        }
        var series: [MetricKey: [Double]] = [:]
        for frame in ordered {
            for reading in frame.readings {
                guard reading.value.isFinite, (-1_000_000...1_000_000).contains(reading.value),
                      let key = metric(reading, ports: portMap, devices: deviceMap) else { continue }
                series[key, default: []].append(key.scale * reading.value)
            }
        }
        guard series.count <= 128 else { throw DiagnoseError.tooLarge }
        let metrics = try series.map { key, values -> DiagnoseReport.Metric in
            guard values.count <= 10_000_000 else { throw DiagnoseError.invalidSelection }
            let minimum = values.min()!, maximum = values.max()!
            let mean = min(maximum, max(minimum, values.reduce(0, +) / Double(values.count)))
            return .init(code: key.code, portIndex: key.port, deviceIndex: key.device, unit: key.unit,
                         samples: values.count, min: minimum, max: maximum, mean: mean)
        }.sorted { ($0.code.rawValue, $0.portIndex ?? 0, $0.deviceIndex ?? 0) < ($1.code.rawValue, $1.portIndex ?? 0, $1.deviceIndex ?? 0) }
        let eventCounts = Dictionary(grouping: events.compactMap { DiagnoseReport.EventCode(rawValue: $0.kind) }, by: { $0 })
        let summary = try eventCounts.map { code, values -> DiagnoseReport.Event in
            guard values.count <= 10_000_000 else { throw DiagnoseError.invalidSelection }
            return .init(code: code, count: values.count)
        }.sorted { $0.code.rawValue < $1.code.rawValue }
        let knownFindings = findings.compactMap { finding -> FindingKey? in
            guard let category = DiagnoseReport.Category(rawValue: finding.category),
                  let confidence = DiagnoseReport.Confidence(rawValue: finding.confidence.lowercased()) else { return nil }
            return FindingKey(category: category, confidence: confidence)
        }
        let diagnoses = try Dictionary(grouping: knownFindings, by: { $0 }).map { key, values -> DiagnoseReport.Finding in
            guard values.count <= 10_000_000 else { throw DiagnoseError.invalidSelection }
            return .init(category: key.category, confidence: key.confidence, count: values.count)
        }.sorted { ($0.category.rawValue, $0.confidence.rawValue) < ($1.category.rawValue, $1.confidence.rawValue) }
        guard !ports.isEmpty || !devices.isEmpty || !metrics.isEmpty || !summary.isEmpty || !diagnoses.isEmpty else {
            throw DiagnoseError.emptySelection
        }
        let report = DiagnoseReport(schema: 1, source: source, environmentSource: environmentSource,
            contribute: contribute, model: allowed(context.model, "(Mac|MacBookPro|MacBookAir|Macmini|MacPro|iMac|iMacPro|MacBook)[0-9]{1,2},[0-9]{1,2}"),
            chip: allowed(context.chip, "Apple M[1-9][0-9]?( (Pro|Max|Ultra))?"), osVersion: context.osVersion,
            build: allowed(context.build, "[0-9]{2}[A-Z][0-9]{1,5}[a-z]?"), appVersion: appVersion,
            durationSeconds: duration, sampleCount: frames.count, ports: ports, devices: devices,
            metrics: metrics, events: summary, diagnoses: diagnoses)
        _ = try report.encoded()
        return report
    }

    private struct FindingKey: Hashable { let category: DiagnoseReport.Category; let confidence: DiagnoseReport.Confidence }
    private struct MetricKey: Hashable {
        let code: DiagnoseReport.MetricCode; let port: Int?; let device: Int?; let unit: DiagnoseReport.Unit; var scale = 1.0
    }
    private static func metric(_ reading: HistoryFrame.Reading, ports: [String: Int], devices: [String: Int]) -> MetricKey? {
        let port = reading.portID.flatMap { ports[$0] }, device = reading.deviceID.flatMap { devices[$0] }
        let fixed: [String: (DiagnoseReport.MetricCode, String, DiagnoseReport.Unit)] = [
            "cpu": (.cpuUse, "%", .percent), "gpu": (.gpuUse, "%", .percent), "memory": (.memoryUse, "%", .percent),
            "power.battery-net": (.batteryPower, "W", .watts), "power.system-input": (.systemInputPower, "W", .watts),
            "peak.Tp": (.cpuTemperature, "°C", .celsius), "peak.Tg": (.gpuTemperature, "°C", .celsius),
            "smc.TB0T": (.batteryTemperature, "°C", .celsius),
        ]
        if let (code, unit, wireUnit) = fixed[reading.id], reading.unit == unit {
            return .init(code: code, port: nil, device: nil, unit: wireUnit)
        }
        if let localPort = reading.portID, port != nil {
            let code = localPort.replacingOccurrences(of: " ", with: "-")
            if reading.unit == "W" {
                if reading.id == "contract." + code { return .init(code: .pdContract, port: port, device: nil, unit: .watts) }
                if reading.id == "power.port-" + code + "-input" { return .init(code: .portInputPower, port: port, device: nil, unit: .watts) }
                if reading.id == "power.port-" + code + "-output" { return .init(code: .portOutputPower, port: port, device: nil, unit: .watts) }
            }
            let prefix = "link." + localPort + "."
            if reading.unit == "Gb/s", reading.id.hasPrefix(prefix) {
                var name = String(reading.id.dropFirst(prefix.count))
                let receive = name.hasSuffix(".rx")
                if receive { name.removeLast(3) }
                guard transport(name) != nil || ["USB4 / Thunderbolt", "CIO"].contains(name) else { return nil }
                return .init(code: receive ? .linkReceive : .linkTransmit, port: port, device: nil, unit: .gbps)
            }
        }
        if let localDevice = reading.deviceID, device != nil, reading.id == "usb.speed." + localDevice, reading.unit == "Mb/s" {
            return .init(code: .usbNegotiated, port: port, device: device, unit: .gbps, scale: 0.001)
        }
        return nil
    }
    private static func valid(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil
    }
    private static func allowed(_ value: String?, _ pattern: String) -> String? { value.flatMap { valid($0, pattern) ? $0 : nil } }
    private static func transport(_ value: String) -> DiagnoseReport.Transport? {
        switch value {
        case "USB2", "USB 2", "USB 2.0": .USB2
        case "USB3", "USB 3", "USB 3.0", "USB 3.1", "USB 3.2": .USB3
        case "USB4", "USB 4": .USB4
        case "Thunderbolt", "Thunderbolt physical link": .Thunderbolt
        case "DisplayPort", "DP": .DisplayPort
        case "HDMI": .HDMI
        case "PCIe": .PCIe
        default: nil
        }
    }
    private static func role(_ value: String?) -> DiagnoseReport.PowerRole? {
        switch value?.lowercased() {
        case "source", "source (measured output)": .source
        case "sink", "sink (selected pd option)": .sink
        case "dual": .dual
        default: nil
        }
    }
    private static func cable(_ value: String?) -> DiagnoseReport.CableType? {
        switch value { case "Active cable": .active; case "Passive cable": .passive; default: nil }
    }
}
