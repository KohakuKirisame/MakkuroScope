// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Susuwatari

public struct TrendPoint: Sendable, Identifiable {
    public let date: Date
    public let value: Double
    public let segment: Int
    public var id: Date { date }
}

/// A bounded plot and time-weighted statistics over all continuous observed intervals.
public struct Trend: Sendable {
    public private(set) var points: [TrendPoint] = []
    public private(set) var peak: Double?
    public private(set) var minimum: Double?
    public private(set) var seconds = 0.0
    private var area = 0.0
    private var segment = 0
    private var connected = false

    public init() {}

    public var mean: Double? { seconds > 0 ? area / seconds : nil }
    public var wattHours: Double? { seconds > 0 ? area / 3600 : nil }

    public mutating func append(_ value: Double?, at date: Date, expectedInterval: TimeInterval = SamplingInterval.standard) {
        guard let value, value.isFinite else { connected = false; return }
        if let last = points.last {
            let dt = date.timeIntervalSince(last.date)
            guard dt > 0 else { return }
            if connected, dt <= SamplingInterval.maximumGap(for: expectedInterval) {
                area += dt * (last.value + value) / 2
                seconds += dt
            } else {
                segment += 1
            }
        }
        connected = true
        peak = max(peak ?? value, value)
        minimum = min(minimum ?? value, value)
        points.append(.init(date: date, value: value, segment: segment))
        if points.count > 180 { points.removeFirst(points.count - 180) }
    }
}
