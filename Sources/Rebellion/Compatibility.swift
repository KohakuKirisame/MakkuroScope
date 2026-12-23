// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Sibyl

public enum CompatibilityStatus: String, Codable, CaseIterable, Sendable {
    case verified = "Verified"
    case inferred = "Inferred"
    case failed = "Failed"
    case unverified = "Unverified"
    case unavailable = "Unavailable"
}
public struct CompatibilityRecord: Codable, Identifiable, Sendable {
    public let id: UUID
    public var capability: String
    public var context: InterfaceContext
    public var status: CompatibilityStatus
    public var source: String
    public var evidence: String
    public var snapshotID: UUID?
    public var updatedAt: Date
    public init(id: UUID = UUID(), capability: String, context: InterfaceContext, status: CompatibilityStatus = .unverified,
                source: String, evidence: String, snapshotID: UUID? = nil, updatedAt: Date = Date()) {
        self.id = id; self.capability = capability; self.context = context; self.status = status
        self.source = source; self.evidence = evidence; self.snapshotID = snapshotID; self.updatedAt = updatedAt
    }
    public func validate() throws {
        guard !capability.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw InterfaceError.invalid("Capability, source and supporting evidence are required.")
        }
        if status == .verified && !context.complete {
            throw InterfaceError.invalid("Verified entries require a model, chip and macOS build.")
        }
        try InterfacePrivacy.check([capability, source, evidence, context.model, context.chip, context.osVersion, context.build].compactMap { $0 })
    }
}

public enum RebellionFormat: String, CaseIterable, Sendable { case json, csv, text }

public enum CompatibilityReport {
    public static func export(_ records: [CompatibilityRecord], format: RebellionFormat) throws -> Data {
        for record in records { try record.validate() }
        switch format {
        case .json:
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(records)
            guard data.count <= 8_000_000 else { throw InterfaceError.invalid("Compatibility report exceeds 8 MB.") }
            return data
        case .csv:
            var rows = [["capability", "model", "chip", "macOS", "build", "status", "source", "evidence", "updated_at", "snapshot_document"]]
            rows += records.map { [$0.capability, $0.context.model ?? "", $0.context.chip ?? "", $0.context.osVersion,
                                   $0.context.build ?? "", $0.status.rawValue, $0.source, $0.evidence,
                                   $0.updatedAt.ISO8601Format(), $0.snapshotID?.uuidString ?? ""] }
            return Data(rows.map { $0.map(csv).joined(separator: ",") }.joined(separator: "\n").utf8)
        case .text:
            let rows = records.map { "\($0.capability) · \($0.status.rawValue)\n\($0.context.label)\nSource: \($0.source)\nEvidence: \($0.evidence)\nUpdated: \($0.updatedAt.ISO8601Format())" }
            return Data((["MakkuroScope compatibility report", "Statuses are scoped to the listed model, chip and operating-system build."] + rows).joined(separator: "\n\n").utf8)
        }
    }
    public static func decode(_ data: Data) throws -> [CompatibilityRecord] {
        guard data.count <= 8_000_000 else { throw InterfaceError.invalid("Compatibility report exceeds 8 MB.") }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let rows = try decoder.decode([CompatibilityRecord].self, from: data)
        guard rows.count <= 20_000, Set(rows.map(\.id)).count == rows.count else { throw InterfaceError.invalid("Invalid compatibility report.") }
        for row in rows { try row.validate() }
        return rows
    }
    public static func export(_ comparison: InterfaceComparison, format: RebellionFormat) throws -> Data {
        switch format {
        case .json:
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try encoder.encode(comparison)
        case .csv:
            let rows = [["change", "field", "previous_field", "detail", "evidence"]] +
                comparison.changes.map { [$0.kind.rawValue, $0.fieldID, $0.previousID ?? "", $0.detail, $0.evidence] }
            return Data(rows.map { $0.map(csv).joined(separator: ",") }.joined(separator: "\n").utf8)
        case .text:
            return Data((["MakkuroScope interface comparison", "Before: " + comparison.beforeContext.label,
                          "After: " + comparison.afterContext.label] + comparison.notices +
                         comparison.changes.map { "\($0.kind.rawValue) · \($0.fieldID)\n\($0.detail)\n\($0.evidence)" }).joined(separator: "\n\n").utf8)
        }
    }
    private static func csv(_ value: String) -> String {
        // Prevent spreadsheet formula interpretation in human-entered evidence and labels.
        let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first
        let protected = first.map { "=+-@".contains($0) } == true ? "'" + value : value
        return "\"" + protected.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
