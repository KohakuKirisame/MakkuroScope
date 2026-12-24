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
        if field.needsInterpretation {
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
        let experiments = Dictionary(grouping: rows.filter { $0.phase != "history" }, by: \.experimentID)
        // Keep only the most recent response of each kind per field. Repeated
        // runs must never complete one another's missing phases.
        let anchors = field.needsInterpretation && !experiments.isEmpty ? LoadCorrelation.references(in: history) : [:]
        var seen = Set<LoadKind>()
        for response in experiments.values.compactMap({ loadResponse(field: field, rows: $0, anchors: anchors[$0.first?.experimentID] ?? [:]) })
            .sorted(by: { $0.observedAt > $1.observedAt }) where seen.insert(response.kind).inserted {
            let rising = response.load > response.baseline
            let meaning: String
            if field.isCounter {
                meaning = rising ? "Counter rate rises under \(response.kind.label) load" : "Counter rate falls under \(response.kind.label) load"
            } else {
                meaning = rising ? "Rises under \(response.kind.label) load" : "Falls under \(response.kind.label) load"
            }
            let perSecond = field.isCounter ? "/s" : ""
            let detail = "Baseline mean \(format(response.baseline))\(perSecond), load mean \(format(response.load))\(perSecond), recovery mean \(format(response.recovery))\(perSecond). Other activity and thermal lag can also affect the reading."
            var evidence = [InterfaceEvidence(kind: .controlledResponse, detail: detail,
                                               source: "Local \(response.kind.label) experiment", observedAt: response.observedAt)]
            if let match = response.match {
                let info = "\(match.count) aligned samples. Pearson r = \(format(match.overall)), load-only Spearman ρ = \(format(match.active)). Correlation cannot establish the unit or scale."
                evidence.append(.init(kind: .controlledResponse, detail: info, source: match.metric, observedAt: response.observedAt))
            }
            result.append(.init(meaning: response.suggestion ?? meaning, unit: field.unit, scope: scope,
                                confidence: .low, evidence: evidence))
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

    public struct LoadResponse: Identifiable, Sendable {
        public var id: String { field.id }
        public let field: InterfaceField
        public let kind: LoadKind
        public let baseline: Double
        public let load: Double
        public let recovery: Double
        public let observedAt: Date
        let match: LoadCorrelation?
        public var suggestion: String? { match?.suggestion }
    }

    /// Group once for the results panel instead of scanning all observations
    /// for each individual field. Unknown properties are shown first.
    public static func latestResponses(in capture: InterfaceSnapshot) -> [LoadResponse] {
        guard let id = capture.observations.last(where: { $0.experimentID != nil })?.experimentID else { return [] }
        let groups = Dictionary(grouping: capture.observations.filter { $0.experimentID == id }, by: \.fieldID)
        return capture.fields.compactMap { field in
            guard let rows = groups[field.id] else { return nil }
            return loadResponse(field: field, rows: rows.sorted { $0.date < $1.date }, anchors: groups)
        }.sorted { lhs, rhs in
            if (lhs.match == nil) != (rhs.match == nil) { return lhs.match != nil }
            if (lhs.field.needsInterpretation) != (rhs.field.needsInterpretation) { return lhs.field.needsInterpretation }
            return lhs.id < rhs.id
        }
    }

    private static func loadResponse(field: InterfaceField, rows: [FieldObservation],
                                     anchors: [String: [FieldObservation]]) -> LoadResponse? {
        // Original CPU-only captures have neither of the optional tags.
        guard (11...36).contains(rows.count), let first = rows.first, let last = rows.last,
              (first.loadKind == nil) == (first.experimentID == nil),
              rows.allSatisfy({ $0.loadKind == first.loadKind && $0.value.isFinite }),
              rows.prefix(3).allSatisfy({ $0.phase == "baseline" }),
              rows.dropFirst(3).dropLast(3).allSatisfy({ $0.phase == "load" }),
              rows.suffix(3).allSatisfy({ $0.phase == "recovery" }) else { return nil }

        var values: [String: [Double]] = [:]
        for (index, row) in rows.enumerated() {
            if field.isCounter {
                guard index > 0 else { continue }
                let previous = rows[index - 1]
                guard row.value >= previous.value else { return nil }
                // Compare within-phase rates only. A cumulative value rising
                // over time alone provides no evidence of a workload response.
                guard previous.phase == row.phase else { continue }
                let seconds = row.date.timeIntervalSince(previous.date)
                guard seconds > 0 else { return nil }
                values[row.phase, default: []].append((row.value - previous.value) / seconds)
            } else {
                values[row.phase, default: []].append(row.value)
            }
        }
        guard let baseline = values["baseline"], let load = values["load"], let recovery = values["recovery"] else { return nil }
        let before = mean(baseline), during = mean(load), after = mean(recovery)
        let relativeFloor = first.loadKind == .memory ? 0.0001 : 0.02
        let noise = max(standardDeviation(baseline), abs(before) * relativeFloor, 0.000_001)
        let change = during - before
        let matching = load.filter { change > 0 ? $0 - before > noise : before - $0 > noise }
        guard change.isFinite, abs(change) > noise * 3, matching.count * 3 >= load.count * 2,
              abs(after - before) < abs(change) * 0.75 else { return nil }
        let match = field.needsInterpretation ? LoadCorrelation.best(rows: rows, values: baseline + load + recovery,
                                                               active: load, counter: field.isCounter, references: anchors) : nil
        return .init(field: field, kind: first.loadKind ?? .cpu, baseline: before, load: during,
                     recovery: after, observedAt: last.date, match: match)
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
