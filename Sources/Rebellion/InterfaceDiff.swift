// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Sibyl

public enum InterfaceChangeKind: String, Codable, CaseIterable, Sendable {
    case added, removed, renameCandidate, typeChanged, structureChanged, suspectedUnitChange, availabilityChanged
}
public struct InterfaceChange: Codable, Sendable, Identifiable {
    public let kind: InterfaceChangeKind
    public let fieldID: String
    public let previousID: String?
    public let detail: String
    public let evidence: String
    public var id: String { kind.rawValue + ":" + fieldID + ":" + (previousID ?? "") }
}
public struct InterfaceComparison: Codable, Sendable {
    public let beforeID: UUID
    public let afterID: UUID
    public let beforeContext: InterfaceContext
    public let afterContext: InterfaceContext
    public let changes: [InterfaceChange]
    public let notices: [String]
}

public enum InterfaceDiff {
    public static func compare(before: InterfaceSnapshot, after: InterfaceSnapshot) -> InterfaceComparison {
        var changes: [InterfaceChange] = []
        var notices = ["Matching uses service, class, structural position and property key. A same-position peripheral is not proof of the same physical device.",
                       "Missing properties mean absent from this capture. Driver availability, connected devices and the chosen probes can change coverage."]
        if !before.context.complete || !after.context.complete { notices.append("Some machine or build metadata is unavailable; applicability is incomplete.") }
        if before.context.model != after.context.model || before.context.chip != after.context.chip {
            notices.append("This comparison spans hardware models or chips. Differences cannot be attributed to macOS alone.")
        }
        let old = Dictionary(before.fields.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.fields.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldNodes = Dictionary(before.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let newNodes = Dictionary(after.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldChildren = Dictionary(grouping: before.fields.filter { $0.parentKey != nil }, by: { $0.nodeID + ":" + $0.parentKey! })
        let newChildren = Dictionary(grouping: after.fields.filter { $0.parentKey != nil }, by: { $0.nodeID + ":" + $0.parentKey! })
        for id in Set(old.keys).intersection(new.keys).sorted() {
            let a = old[id]!, b = new[id]!
            if a.value.kind != b.value.kind {
                let unavailable = a.value.kind == .unavailable || b.value.kind == .unavailable
                changes.append(.init(kind: unavailable ? .availabilityChanged : .typeChanged, fieldID: id, previousID: nil,
                                     detail: "\(a.value.kind.rawValue) → \(b.value.kind.rawValue)",
                                     evidence: "Typed values in the two captures."))
            }
            if a.unit != b.unit {
                changes.append(.init(kind: .suspectedUnitChange, fieldID: id, previousID: nil,
                                     detail: "\(a.unit ?? "Unknown unit") → \(b.unit ?? "Unknown unit")",
                                     evidence: "Unit metadata changed; a physical scale change requires reference measurements."))
            } else {
                let beforeRefs = before.references.filter { $0.fieldID == id }
                let afterRefs = after.references.filter { $0.fieldID == id }
                if let af = SemanticInference.fit(beforeRefs), let bf = SemanticInference.fit(afterRefs),
                   af.rSquared >= 0.98, bf.rSquared >= 0.98, beforeRefs.first?.unit == afterRefs.first?.unit,
                   beforeRefs.first?.meaning == afterRefs.first?.meaning, abs(bf.slope / af.slope - 1) > 0.05 {
                    changes.append(.init(kind: .suspectedUnitChange, fieldID: id, previousID: nil,
                                         detail: "Reference calibration slope \(af.slope) → \(bf.slope)",
                                         evidence: "At least five paired reference measurements per capture; calibration and hardware differences remain possible."))
                }
            }
            let aChildren = Set((oldChildren[a.nodeID + ":" + a.key] ?? []).map(\.key))
            let bChildren = Set((newChildren[b.nodeID + ":" + b.key] ?? []).map(\.key))
            if a.parentKey != b.parentKey || aChildren != bChildren ||
                ([InterfaceValueKind.array, .dictionary].contains(a.value.kind) && a.value.count != b.value.count) {
                changes.append(.init(kind: .structureChanged, fieldID: id, previousID: nil,
                                     detail: "Member set, parent or collection size changed.",
                                     evidence: "Before: \(aChildren.count) captured children. After: \(bChildren.count) captured children."))
            }
        }
        let removed = before.fields.filter { new[$0.id] == nil }, added = after.fields.filter { old[$0.id] == nil }
        for field in removed {
            changes.append(.init(kind: .removed, fieldID: field.id, previousID: nil, detail: field.key,
                                 evidence: "Present only in the earlier capture."))
        }
        for field in added {
            changes.append(.init(kind: .added, fieldID: field.id, previousID: nil, detail: field.key,
                                 evidence: "Present only in the later capture."))
        }
        for a in removed where [.integer, .real, .boolean].contains(a.value.kind) {
            let matches = added.filter { b in
                a.nodeID == b.nodeID && a.value.kind == b.value.kind && a.unit == b.unit &&
                a.parentKey == b.parentKey && oldNodes[a.nodeID]?.registryClass == newNodes[b.nodeID]?.registryClass &&
                similarity(a.key, b.key) >= 0.65
            }
            if matches.count == 1, let b = matches.first {
                let reverse = removed.filter { $0.nodeID == b.nodeID && $0.value.kind == b.value.kind &&
                    $0.unit == b.unit && $0.parentKey == b.parentKey && similarity($0.key, b.key) >= 0.65 }
                if reverse.count == 1 {
                    changes.append(.init(kind: .renameCandidate, fieldID: b.id, previousID: a.id,
                                         detail: "\(a.key) → \(b.key)",
                                         evidence: "Unique similar name in the same service position with matching type and unit. Add/remove records are retained; behavior has not established a rename."))
                }
            }
        }
        for id in Set(oldNodes.keys).union(newNodes.keys).sorted() {
            let a = oldNodes[id], b = newNodes[id]
            if a?.registryClass != b?.registryClass || a?.ancestry != b?.ancestry {
                changes.append(.init(kind: .structureChanged, fieldID: id, previousID: nil,
                                     detail: "\(a?.registryClass ?? "Absent") → \(b?.registryClass ?? "Absent")",
                                     evidence: "Service class or ancestry differs at this structural position."))
            }
        }
        return .init(beforeID: before.id, afterID: after.id, beforeContext: before.context, afterContext: after.context,
                     changes: changes.sorted { $0.id < $1.id }, notices: notices)
    }

    private static func similarity(_ lhs: String, _ rhs: String) -> Double {
        func grams(_ value: String) -> Set<String> {
            let text = Array(value.lowercased().filter { $0.isLetter || $0.isNumber })
            guard text.count >= 2 else { return [String(text)] }
            return Set((0..<(text.count - 1)).map { String(text[$0...($0 + 1)]) })
        }
        let a = grams(lhs), b = grams(rhs)
        return Double(a.intersection(b).count) / Double(max(1, a.union(b).count))
    }
}
