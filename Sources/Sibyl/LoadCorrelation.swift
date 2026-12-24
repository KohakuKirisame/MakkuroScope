// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A typed reference is a clue about a field's meaning, never a calibration.
/// Match only the same experiment and exact frames. A two-level step can give
/// a perfect overall correlation even for unrelated fields, so also require
/// matching rank variation *within* the load interval.
struct LoadCorrelation: Sendable {
    let metric: String
    let count: Int
    let overall: Double
    let active: Double
    var suggestion: String {
        overall > 0 ? "Possible indicator of \(metric)" : "Possible inverse indicator of \(metric)"
    }

    private static let anchors: [LoadKind: [(String, String)]] = [
        .cpu: [("measurements.cpu", "CPU utilization"), ("measurements.cpu.watts", "Estimated CPU power")],
        .gpu: [("measurements.gpu", "GPU utilization"), ("measurements.gpu.watts", "Estimated GPU power")],
        .memory: [("measurements.memory.used", "Used memory")],
        .externalStorage: [("measurements.disk.read", "Disk read throughput"), ("measurements.disk.write", "Disk write throughput")]
    ]
    private static let ids = Set(anchors.values.flatMap { $0.map(\.0) })
    static func references(in history: [FieldObservation]) -> [UUID?: [String: [FieldObservation]]] {
        let known = history.filter { $0.experimentID != nil && ids.contains($0.fieldID) }
        return Dictionary(grouping: known, by: \.experimentID).mapValues { Dictionary(grouping: $0, by: \.fieldID) }
    }

    static func best(rows: [FieldObservation], values: [Double], active: [Double],
                     counter: Bool, references: [String: [FieldObservation]]) -> Self? {
        guard let first = rows.first, let kind = first.loadKind, first.experimentID != nil,
              !ids.contains(first.fieldID), Set(active).count >= 3 else { return nil }
        var best: Self?
        for (id, name) in anchors[kind] ?? [] {
            guard let samples = references[id], samples.count == rows.count else { continue }
            let sorted = samples.sorted { $0.date < $1.date }
            guard zip(rows, sorted).allSatisfy({ row, ref in
                ref.experimentID == first.experimentID && ref.loadKind == kind && ref.value.isFinite &&
                ref.phase == row.phase && ref.date == row.date
            }) else { continue }
            let matched = sorted.enumerated().compactMap { i, row in
                counter && (i == 0 || sorted[i-1].phase != row.phase) ? nil : row
            }
            let during = matched.filter { $0.phase == "load" }.map(\.value)
            guard Set(during).count >= 3,
                  let r = correlation(values, matched.map(\.value)), abs(r) >= 0.94,
                  let rho = correlation(ranks(active), ranks(during)), abs(rho) >= 0.8, r.sign == rho.sign,
                  abs(r) > abs(best?.overall ?? 0) else { continue }
            best = Self(metric: name, count: values.count, overall: r, active: rho)
        }
        return best
    }

    private static func correlation(_ a: [Double], _ b: [Double]) -> Double? {
        guard a.count == b.count, a.count >= 4 else { return nil }
        let x = a.reduce(0, +) / Double(a.count), y = b.reduce(0, +) / Double(b.count)
        var xx = 0.0, yy = 0.0, xy = 0.0
        for (p, q) in zip(a, b) {
            xx += (p - x) * (p - x)
            yy += (q - y) * (q - y)
            xy += (p - x) * (q - y)
        }
        let result = xy / (sqrt(xx) * sqrt(yy))
        return result.isFinite ? min(1, max(-1, result)) : nil
    }

    /// Average ranks for ties. Each interval contains at most 30 samples.
    private static func ranks(_ values: [Double]) -> [Double] {
        values.map { v in values.reduce(0.0) { $0 + ($1 < v ? 1 : $1 == v ? 0.5 : 0) } }
    }
}
