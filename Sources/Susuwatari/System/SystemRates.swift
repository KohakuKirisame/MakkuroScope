// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

struct SystemByteCounters: Equatable {
    let first: UInt64
    let second: UInt64
}

struct SystemRateBaseline<Key: Hashable> {
    private var previous: (time: TimeInterval, counters: [Key: SystemByteCounters])?
    private(set) var deviceRates: [Key: (first: Double?, second: Double?)] = [:]

    mutating func reset() {
        previous = nil
        deviceRates.removeAll()
    }

    /// A complete, stable device set is required. Never turn lost counters into zero traffic.
    mutating func update(_ counters: [Key: SystemByteCounters]?, at time: TimeInterval) -> (first: Double?, second: Double?)? {
        let old = previous
        deviceRates.removeAll(keepingCapacity: true)
        guard let counters, !counters.isEmpty, time.isFinite else {
            previous = nil
            return nil
        }
        previous = (time, counters)
        guard let old, time > old.time else { return nil }
        let elapsed = time - old.time
        // A different drive or interface may appear without interrupting this one.
        func delta(_ current: UInt64, _ prior: UInt64) -> Double? {
            guard current >= prior else { return nil }
            let rate = Double(current - prior) / elapsed
            return rate.isFinite ? rate : nil
        }
        for (key, counter) in counters {
            guard let earlier = old.counters[key] else { continue }
            deviceRates[key] = (delta(counter.first, earlier.first), delta(counter.second, earlier.second))
        }
        guard old.counters.keys == counters.keys else { return nil }
        func rate(_ keyPath: KeyPath<SystemByteCounters, UInt64>) -> Double? {
            var bytes: UInt64 = 0
            for (key, current) in counters {
                guard let earlier = old.counters[key], current[keyPath: keyPath] >= earlier[keyPath: keyPath] else { return nil }
                let delta = current[keyPath: keyPath] - earlier[keyPath: keyPath]
                let addition = bytes.addingReportingOverflow(delta)
                guard !addition.overflow else { return nil }
                bytes = addition.partialValue
            }
            let result = Double(bytes) / elapsed
            return result.isFinite ? result : nil
        }
        return (rate(\.first), rate(\.second))
    }
}
