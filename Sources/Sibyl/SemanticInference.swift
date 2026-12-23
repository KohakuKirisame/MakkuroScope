// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

public enum SemanticInference {
    public static func candidates(field: InterfaceField, history: [FieldObservation] = [],
                                  references: [ReferenceMeasurement] = [], scope: String = "This captured service instance") -> [SemanticCandidate] {
        var result: [SemanticCandidate] = []
        if let meaning = field.meaning {
            result.append(.init(meaning: meaning, unit: field.unit, scope: scope,
                                confidence: field.evidence.contains(where: { $0.kind == .fieldName }) ? .low : .high,
                                evidence: field.evidence.isEmpty ? [.init(kind: .documented, detail: "Interpretation retained from the typed collector.", source: field.source)] : field.evidence))
        }
        let rows = history.filter { $0.fieldID == field.id && $0.value.isFinite }.sorted { $0.date < $1.date }
        if field.meaning == nil {
            let key = field.key.lowercased()
            let nameMeaning: String?
            if key.contains("count") { nameMeaning = "Count-like quantity" }
            else if key.contains("temperature") { nameMeaning = "Temperature-related quantity" }
            else if key.contains("voltage") { nameMeaning = "Voltage-related quantity" }
            else if key.contains("current") && !key.contains("capacity") { nameMeaning = "Current-related quantity" }
            else if key.contains("power") { nameMeaning = "Power-related quantity" }
            else if key.contains("byte") { nameMeaning = "Byte-related quantity" }
            else if key.contains("time") || key.contains("tick") { nameMeaning = "Time-related quantity" }
            else { nameMeaning = nil }
            if let nameMeaning {
                result.append(.init(meaning: nameMeaning, unit: nil, scope: scope, confidence: .low,
                                    evidence: [.init(kind: .fieldName, detail: "The property name suggests this category. Scale, reset behavior and exact meaning are unverified.", source: field.source)]))
            }
        }
        if rows.count >= 5, let first = rows.first, let last = rows.last, first.date < last.date,
           last.value > first.value, zip(rows, rows.dropFirst()).allSatisfy({ $0.value <= $1.value }) {
            result.append(.init(meaning: "Observed nondecreasing quantity", unit: field.unit, scope: scope, confidence: .moderate,
                                evidence: [.init(kind: .historical, detail: "\(rows.count) ordered observations increased without a reset over \(Int(last.date.timeIntervalSince(first.date))) seconds. A cumulative counter is a candidate; reset scope is unknown.",
                                                 source: "Local numeric history", observedAt: last.date)]))
        }
        let baseline = rows.filter { $0.phase == "baseline" }.map(\.value)
        let active = rows.filter { $0.phase == "load" }.map(\.value)
        let recovery = rows.filter { $0.phase == "recovery" }.map(\.value)
        // Cumulative counters must be compared as rates; comparing their means would create a spurious load response.
        if !field.isCounter, baseline.count >= 3, active.count >= 5, recovery.count >= 3 {
            let before = mean(baseline), during = mean(active), after = mean(recovery)
            let noise = max(standardDeviation(baseline), abs(before) * 0.02, 0.000_001)
            if abs(during - before) > noise * 3, abs(after - before) < abs(during - before) * 0.75 {
                result.append(.init(meaning: "Response associated with a CPU load interval", unit: field.unit, scope: scope, confidence: .low,
                                    evidence: [.init(kind: .controlledResponse,
                                        detail: "Baseline mean \(format(before)); load mean \(format(during)); recovery mean \(format(after)). One CPU worker was active only during load. Other activity and thermal lag remain possible explanations; exact semantics are unresolved.",
                                        source: "User-confirmed local CPU experiment", observedAt: rows.last!.date)]))
            }
        }
        let groups = Dictionary(grouping: references.filter { $0.fieldID == field.id }, by: { $0.meaning + "\u{1f}" + $0.unit })
        for samples in groups.values {
            guard samples.count >= 5, let fit = fit(samples), fit.rSquared >= 0.98, let sample = samples.first else { continue }
            result.append(.init(meaning: sample.meaning, unit: sample.unit, scope: scope, confidence: .moderate,
                                evidence: [.init(kind: .referenceMeasurement,
                                    detail: "\(samples.count) paired measurements: reference = \(format(fit.slope)) × raw + \(format(fit.intercept)); R² \(format(fit.rSquared)). User-supplied reference labels and calibration apply only to this sampled range.",
                                    source: Array(Set(samples.map(\.source))).sorted().joined(separator: "; "),
                                    observedAt: samples.map(\.measuredAt).max()!)]))
        }
        return result
    }

    public struct ReferenceFit: Codable, Sendable {
        public let slope: Double
        public let intercept: Double
        public let rSquared: Double
    }
    public static func fit(_ references: [ReferenceMeasurement]) -> ReferenceFit? {
        guard references.count >= 5, Set(references.map(\.unit)).count == 1, Set(references.map(\.meaning)).count == 1,
              references.allSatisfy({ $0.rawValue.isFinite && $0.referenceValue.isFinite }) else { return nil }
        let x = references.map(\.rawValue), y = references.map(\.referenceValue)
        let xm = mean(x), ym = mean(y)
        let xx = x.reduce(0) { $0 + pow($1 - xm, 2) }, yy = y.reduce(0) { $0 + pow($1 - ym, 2) }
        guard xx > max(1e-12, abs(xm) * 1e-12), yy > 1e-12 else { return nil }
        let xy = zip(x, y).reduce(0) { $0 + ($1.0 - xm) * ($1.1 - ym) }
        let slope = xy / xx, intercept = ym - slope * xm, rSquared = min(1, max(0, xy * xy / (xx * yy)))
        guard slope.isFinite, intercept.isFinite, rSquared.isFinite, slope != 0 else { return nil }
        return .init(slope: slope, intercept: intercept, rSquared: rSquared)
    }
    private static func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
    private static func standardDeviation(_ values: [Double]) -> Double {
        let average = mean(values); return sqrt(values.reduce(0) { $0 + pow($1 - average, 2) } / Double(values.count))
    }
    private static func format(_ value: Double) -> String { String(format: "%.5g", value) }
}
