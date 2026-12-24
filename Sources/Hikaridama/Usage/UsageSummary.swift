// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import Susuwatari

public enum UsageMetric: String, CaseIterable, Identifiable, Sendable {
    case charging, link, throughput, adapter, contract
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .charging: "Battery charging · measured"
        case .link: "Negotiated link rate"
        case .throughput: "Storage throughput · tested"
        case .adapter: "Adapter rating · reported"
        case .contract: "Selected PD contract"
        }
    }
    public var unit: String {
        switch self {
        case .charging, .adapter, .contract: "W"
        case .link: "Gb/s"
        case .throughput: "MB/s"
        }
    }
    public var boundaries: [Double] {
        switch self {
        case .charging, .adapter, .contract: [5, 15, 30, 60, 100, 140]
        case .link: [0.48, 5, 10, 20, 40, 80]
        case .throughput: [100, 250, 500, 1_000, 2_000, 4_000]
        }
    }
    public var bucketLabels: [String] {
        let values = boundaries.map { $0.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US_POSIX"))) }
        return ["0–<" + values[0]] + zip(values, values.dropFirst()).map { $0 + "–<" + $1 } + [values.last! + "+"]
    }
}

/// Only fixed histogram counters cross the network boundary. Raw observations
/// and device identities never become part of this type.
public struct UsageBins: Codable, Equatable, Sendable {
    public private(set) var charging = [Int](repeating: 0, count: 7)
    public private(set) var link = [Int](repeating: 0, count: 7)
    public private(set) var throughput = [Int](repeating: 0, count: 7)
    public private(set) var adapter = [Int](repeating: 0, count: 7)
    public private(set) var contract = [Int](repeating: 0, count: 7)
    static let maximum = 10_000_000

    public init() {}

    public private(set) subscript(_ metric: UsageMetric) -> [Int] {
        get {
            switch metric {
            case .charging: charging
            case .link: link
            case .throughput: throughput
            case .adapter: adapter
            case .contract: contract
            }
        }
        set {
            switch metric {
            case .charging: charging = newValue
            case .link: link = newValue
            case .throughput: throughput = newValue
            case .adapter: adapter = newValue
            case .contract: contract = newValue
            }
        }
    }

    mutating func record(_ value: Double?, for metric: UsageMetric) {
        guard let value, value.isFinite, value >= 0 else { return }
        let index = metric.boundaries.firstIndex(where: { value < $0 }) ?? 6
        var counts = self[metric]
        if counts[index] < Self.maximum { counts[index] += 1 }
        self[metric] = counts
    }

    var valid: Bool {
        UsageMetric.allCases.allSatisfy { self[$0].count == 7 && self[$0].allSatisfy { (0...Self.maximum).contains($0) } }
    }
}

public struct UsageDimensions: Sendable, Equatable {
    public let model: String?
    public let osVersion: String?
    public let appVersion: String?

    public init(model: String?, osVersion: String?, appVersion: String?) {
        self.model = Self.matches(model, pattern: "^[A-Za-z]{2,20}[0-9]{1,3},[0-9]{1,3}$")
        self.osVersion = Self.version(osVersion)
        self.appVersion = Self.version(appVersion)
    }

    private static func matches(_ value: String?, pattern: String) -> String? {
        guard let value, value.utf8.count <= 64,
              value.range(of: pattern, options: .regularExpression)?.lowerBound == value.startIndex,
              value.range(of: pattern, options: .regularExpression)?.upperBound == value.endIndex else { return nil }
        return value
    }
    static func version(_ value: String?) -> String? {
        matches(value, pattern: "^[0-9]{1,3}\\.[0-9]{1,3}(\\.[0-9]{1,3})?$")
    }
}

public struct UsageSummary: Codable, Equatable, Identifiable, Sendable {
    public private(set) var schema: Int
    public private(set) var installationID: String?
    public private(set) var initial: Bool?
    public let day: String
    public let requestID: String
    public let weekID: String
    public let monthID: String
    public let model: String?
    public let osVersion: String?
    public internal(set) var appVersion: String?
    public internal(set) var bins: UsageBins
    public var id: String { requestID }

    init(day: String, dimensions: UsageDimensions, weekID: String, monthID: String,
         installationID: String? = nil) {
        schema = installationID == nil ? 2 : 3
        self.installationID = installationID
        initial = installationID == nil ? nil : false
        self.day = day
        requestID = Self.randomID()
        self.weekID = weekID
        self.monthID = monthID
        model = dimensions.model; osVersion = dimensions.osVersion; appVersion = dimensions.appVersion
        bins = UsageBins()
    }

    // Only migrate an open draft. A queued retry preserves its exact wire format.
    mutating func attachInstallation(_ token: String) {
        schema = 3
        installationID = token
        initial = false
    }

    func firstSnapshot() -> Self {
        var copy = self
        copy.initial = true
        return copy
    }

    static func randomID() -> String {
        String(format: "%016llx%016llx", UInt64.random(in: .min ... .max), UInt64.random(in: .min ... .max))
    }

    static func validID(_ value: String) -> Bool {
        value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    public func json() throws -> String {
        String(decoding: try encoded(), as: UTF8.self)
    }

    func encoded() throws -> Data {
        guard valid else { throw UsageError.invalidState }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }

    var valid: Bool {
        let dimensions = UsageDimensions(model: model, osVersion: osVersion, appVersion: appVersion)
        let ids = [requestID, weekID, monthID] + [installationID].compactMap { $0 }
        let format = (schema == 2 && installationID == nil && initial == nil)
            || (schema == 3 && installationID != nil && initial != nil)
        return format && UsageDay.valid(day) && Set(ids).count == ids.count && ids.allSatisfy(Self.validID)
            && dimensions.model == model && dimensions.osVersion == osVersion && dimensions.appVersion == appVersion && bins.valid
    }
}

/// This projection is constructed from live snapshots only. No raw fields or
/// source strings are copied into persisted statistics.
struct UsageObservation: Sendable {
    let capturedAt: Date
    var charging: Double?
    var links: [Double]
    var adapter: Double?
    var contracts: [Double]

    init(snapshot: Snapshot) {
        capturedAt = snapshot.capturedAt
        let power = snapshot.power
        charging = power?.battery?.externalConnected == true && power?.isCharging == true
            ? power?.channels.first(where: { $0.id == "battery-net" })?.watts : nil
        links = (snapshot.ports ?? []).filter { $0.connected == true }.flatMap { port in
            port.links.filter { $0.active == true }.compactMap(\.negotiatedGbps)
        }
        adapter = power?.adapterWatts.map(Double.init)
        contracts = (power?.portPower ?? []).filter { $0.connected == true }.compactMap { $0.selectedContract?.watts }
    }

    init(at: Date, charging: Double? = nil, links: [Double] = [], adapter: Double? = nil, contracts: [Double] = []) {
        capturedAt = at; self.charging = charging; self.links = links; self.adapter = adapter; self.contracts = contracts
    }
}

enum UsageDay {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static func identifier(at date: Date) -> String {
        let values = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", values.year!, values.month!, values.day!)
    }

    static func earliest(at date: Date) -> String {
        identifier(at: calendar.date(byAdding: .day, value: -35, to: date)!)
    }

    static func valid(_ value: String) -> Bool { date(value) != nil }

    static func date(_ value: String) -> Date? {
        guard value.utf8.count == 10, value.hasPrefix("20") else { return nil }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return nil }
        return identifier(at: date) == value ? date : nil
    }
}

enum UsageError: LocalizedError {
    case invalidState, invalidResponse
    var errorDescription: String? {
        switch self {
        case .invalidState: "The local usage summary is invalid. Turn off usage statistics to clear it."
        case .invalidResponse: "The service did not confirm acceptance. The same summary is retained for retry."
        }
    }
}
