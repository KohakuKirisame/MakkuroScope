// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Calcifer

public struct Stability: Sendable {
    public let assessed: Int
    public let clean: Int
    public var score: Int? {
        assessed == 0 ? nil : Int((100 * Double(clean) / Double(assessed)).rounded())
    }

    public init(failureCounts counts: [UInt64]) {
        assessed = counts.count
        clean = counts.filter { $0 == 0 }.count
    }
}

/// A source's negotiated setpoint is not a voltmeter. Estimate the combined resistance
/// of the supply, cable and connectors from load-dependent droop at a fixed contract.
public struct ChargingPath: Sendable {
    private struct Sample: Sendable, Equatable { let volts, amps: Double }
    private var samples: [Sample] = []
    private var contract: Double?
    public private(set) var portID: String?
    public var count: Int { samples.count }
    public init() {}

    public mutating func observe(power: Power?) {
        guard let power, let id = power.soleInputPortID,
              let fixed = power.portPower.first(where: { $0.portID == id })?.fixedContractVolts,
              let input = power.channels.first(where: { $0.id == "system-input" }),
              let volts = input.volts, let amps = input.amps, let watts = input.watts,
              fixed > 0, amps > 0.05, abs(volts - fixed) < fixed * 0.1,
              abs(volts * amps - watts) < max(1, watts * 0.1) else {
            self = Self()
            return
        }
        if portID != id || contract != fixed { self = Self() }
        portID = id
        contract = fixed
        let observation = Sample(volts: volts, amps: amps)
        guard !samples.contains(observation) else { return }
        samples.append(observation)
        if samples.count > 120 { samples.removeFirst() }
    }

    public var milliohms: Double? {
        guard samples.count >= 12, let low = samples.map(\.amps).min(),
              let high = samples.map(\.amps).max(), high - low >= 0.5 else { return nil }
        let n = Double(samples.count)
        let current = samples.reduce(0) { $0 + $1.amps } / n
        let voltage = samples.reduce(0) { $0 + $1.volts } / n
        var vi = 0.0, ii = 0.0, vv = 0.0
        for sample in samples {
            let v = sample.volts - voltage
            let i = sample.amps - current
            vi += i * v
            ii += i * i
            vv += v * v
        }
        guard vi < 0, ii > 0, vv > 0, vi * vi / (ii * vv) >= 0.8 else { return nil }
        return -1000 * vi / ii
    }
}

/// Measured cable-end voltages only. Neither endpoint comes from a PD power profile.
public struct CableDrop: Sendable {
    public private(set) var samples: [Double] = []
    public init() {}

    public mutating func add(source: Double, sink: Double, amps: Double) -> Bool {
        guard source.isFinite, sink.isFinite, amps.isFinite, source >= sink, sink > 0, amps > 0 else { return false }
        let milliohms = 1000 * (source - sink) / amps
        guard milliohms.isFinite else { return false }
        samples.append(milliohms)
        return true
    }

    public var medianMilliohms: Double? {
        guard samples.count >= 3 else { return nil }
        let values = samples.sorted()
        return (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
    }
}
