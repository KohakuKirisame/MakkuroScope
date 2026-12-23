// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

public struct SiliconReport: Encodable, Sendable {
    public let processor: String?
    public let groups: [SiliconGroup]
    public let status: String
    public let intervalSeconds: Double?

    public init(groups: [SiliconGroup], processor: String? = nil, status: String = "Unavailable", intervalSeconds: Double? = nil) {
        self.processor = processor
        self.groups = groups
        self.status = status
        self.intervalSeconds = intervalSeconds
    }
}

public struct SiliconGroup: Encodable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let coreCount: Int?
    /// Active core-time / total core-time, or active GPU/ANE residency / total residency.
    public let utilizationPercent: Double?
    /// Residency-weighted frequency during active time. An idle interval has no active frequency.
    public let frequencyMHz: Double?
    /// Firmware energy-model counter difference / elapsed time; not an electrical rail measurement.
    public let watts: Double?
    public let source: String

    public init(id: String, name: String, coreCount: Int? = nil, utilizationPercent: Double?, frequencyMHz: Double?, watts: Double?, source: String) {
        self.id = id
        self.name = name
        self.coreCount = coreCount
        self.utilizationPercent = utilizationPercent
        self.frequencyMHz = frequencyMHz
        self.watts = watts
        self.source = source
    }
}

struct SiliconState: Equatable {
    let name: String
    let ticks: Int64
}

struct SiliconResidency {
    let active: Double
    let total: Double
    let weightedMHz: Double?

    var utilization: Double { 100 * active / total }
    var frequency: Double? { active > 0 ? weightedMHz.map { $0 / active } : nil }
}

enum SiliconMath {
    static func watts(previous: Int64, current: Int64, unit: String, seconds: Double) -> Double? {
        guard previous >= 0, current >= previous, seconds.isFinite, seconds > 0 else { return nil }
        let scale: Double
        switch unit {
        case "J": scale = 1
        case "mJ": scale = 1e-3
        case "uJ", "µJ": scale = 1e-6
        case "nJ": scale = 1e-9
        default: return nil
        }
        let value = Double(current - previous) * scale / seconds
        return value.isFinite ? value : nil
    }

    static func residency(previous: [SiliconState], current: [SiliconState], frequencies: [String: Double]) -> SiliconResidency? {
        guard !current.isEmpty, previous.count == current.count,
              Set(previous.map(\.name)).count == previous.count,
              Set(current.map(\.name)).count == current.count else { return nil }
        let baseline = Dictionary(uniqueKeysWithValues: previous.map { ($0.name, $0.ticks) })
        var active = 0.0, total = 0.0, weighted = 0.0
        var frequencyKnown = true
        var inactiveSeen = false
        for state in current {
            guard let before = baseline[state.name], before >= 0, state.ticks >= before else { return nil }
            let ticks = Double(state.ticks - before)
            total += ticks
            if ["IDLE", "OFF", "DOWN"].contains(state.name.uppercased()) {
                inactiveSeen = true
                continue
            }
            active += ticks
            if ticks > 0 {
                if let mhz = frequencies[state.name], mhz.isFinite, mhz > 0 { weighted += ticks * mhz }
                else { frequencyKnown = false }
            }
        }
        guard inactiveSeen, total > 0, total.isFinite else { return nil }
        return SiliconResidency(active: active, total: total, weightedMHz: frequencyKnown ? weighted : nil)
    }

    /// A partial collection cannot describe a complete CPU or cluster.
    static func aggregate(_ values: [SiliconResidency?]) -> SiliconResidency? {
        guard !values.isEmpty, values.allSatisfy({ $0 != nil }) else { return nil }
        let present = values.compactMap { $0 }
        let total = present.reduce(0) { $0 + $1.total }
        let active = present.reduce(0) { $0 + $1.active }
        let weighted = present.allSatisfy { $0.weightedMHz != nil }
            ? present.reduce(0) { $0 + ($1.weightedMHz ?? 0) } : nil
        guard total > 0 else { return nil }
        return SiliconResidency(active: active, total: total, weightedMHz: weighted)
    }

    static func frequencies(states: [SiliconState], table: [Double], gpu: Bool) -> [String: Double] {
        var result: [String: Double] = [:]
        for state in states {
            let text = state.name
            let index: Int?
            if gpu, text.hasPrefix("P") { index = Int(text.dropFirst()) }
            else if text.hasPrefix("V"), let split = text.firstIndex(of: "P") {
                index = Int(text[text.index(after: text.startIndex)..<split])
            } else { index = nil }
            if let index, table.indices.contains(index), table[index] > 0 { result[text] = table[index] }
        }
        return result
    }
}
