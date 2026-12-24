// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import ScopeCore

public struct InterfaceContext: Codable, Hashable, Sendable {
    public let model: String?
    public let chip: String?
    public let osVersion: String
    public let build: String?
    public init(model: String?, chip: String?, osVersion: String, build: String?) {
        self.model = model; self.chip = chip; self.osVersion = osVersion; self.build = build
    }
    public static var current: Self {
        let value = MachineContext.current
        return Self(model: value.model, chip: value.chip, osVersion: value.osVersion, build: value.build)
    }
    public var label: String { [model ?? "Unknown model", chip ?? "Unknown chip", "macOS " + osVersion, build ?? "Unknown build"].joined(separator: " · ") }
    public var complete: Bool { model != nil && chip != nil && build != nil }
}

public enum InterfaceValueKind: String, Codable, Sendable, CaseIterable {
    case integer, real, boolean, dictionary, array, data, string, unavailable
}

public struct InterfaceValue: Codable, Equatable, Sendable {
    public let kind: InterfaceValueKind
    /// Decimal representation preserves integer counter precision; text and raw bytes are never retained.
    public let number: String?
    public let boolean: Bool?
    public let count: Int?
    public init(kind: InterfaceValueKind, number: String? = nil, boolean: Bool? = nil, count: Int? = nil) {
        self.kind = kind; self.number = number; self.boolean = boolean; self.count = count
    }
    public static func numeric(_ value: Double?) -> Self {
        guard let value, value.isFinite else { return .init(kind: .unavailable) }
        return .init(kind: .real, number: String(value))
    }
    public var numeric: Double? { number.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }
    public var label: String {
        if let number { return number }
        if let boolean { return boolean ? "true" : "false" }
        switch kind {
        case .unavailable: return "Unavailable"
        case .string: return "String · content omitted"
        case .data: return "Data · \(count ?? 0) bytes · content omitted"
        case .dictionary, .array: return "\(kind.rawValue) · \(count ?? 0) members"
        default: return kind.rawValue
        }
    }
}

public enum EvidenceKind: String, Codable, Sendable { case documented, fieldName, historical, controlledResponse, referenceMeasurement, userReview }
public enum SemanticConfidence: String, Codable, CaseIterable, Sendable { case low, moderate, high }
public struct InterfaceEvidence: Codable, Equatable, Sendable {
    public let kind: EvidenceKind
    public let detail: String
    public let source: String
    public let observedAt: Date
    public init(kind: EvidenceKind, detail: String, source: String, observedAt: Date = Date()) {
        self.kind = kind; self.detail = detail; self.source = source; self.observedAt = observedAt
    }
}
public struct SemanticCandidate: Codable, Equatable, Sendable, Identifiable {
    public let meaning: String
    public let unit: String?
    public let scope: String
    public let confidence: SemanticConfidence
    public let evidence: [InterfaceEvidence]
    public var id: String { meaning + ":" + (unit ?? "unknown") }
    public init(meaning: String, unit: String?, scope: String, confidence: SemanticConfidence, evidence: [InterfaceEvidence]) {
        self.meaning = meaning; self.unit = unit; self.scope = scope; self.confidence = confidence; self.evidence = evidence
    }
}

public struct InterfaceField: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let nodeID: String
    public let key: String
    public let parentKey: String?
    public let value: InterfaceValue
    public let unit: String?
    public let source: String
    public let meaning: String?
    public let isCounter: Bool
    public let evidence: [InterfaceEvidence]
    /// A family inferred from a key alone leaves its physical purpose open.
    public var needsInterpretation: Bool {
        meaning == nil || (!evidence.isEmpty && evidence.allSatisfy { $0.kind == .fieldName })
    }
    public init(id: String, nodeID: String, key: String, parentKey: String? = nil, value: InterfaceValue,
                unit: String? = nil, source: String, meaning: String? = nil, isCounter: Bool = false,
                evidence: [InterfaceEvidence] = []) {
        self.id = id; self.nodeID = nodeID; self.key = key; self.parentKey = parentKey; self.value = value
        self.unit = unit; self.source = source; self.meaning = meaning; self.isCounter = isCounter; self.evidence = evidence
    }
}

public struct InterfaceNode: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let service: String
    public let registryClass: String
    public let ancestry: [String]
    public let scope: String
    public init(id: String, service: String, registryClass: String, ancestry: [String] = [], scope: String) {
        self.id = id; self.service = service; self.registryClass = registryClass; self.ancestry = ancestry; self.scope = scope
    }
}

public struct FieldObservation: Codable, Equatable, Sendable {
    public let fieldID: String
    public let value: Double
    public let date: Date
    public let phase: String
    public let loadKind: LoadKind?
    public let experimentID: UUID?
    public init(fieldID: String, value: Double, date: Date = Date(), phase: String = "history",
                loadKind: LoadKind? = nil, experimentID: UUID? = nil) {
        self.fieldID = fieldID; self.value = value; self.date = date; self.phase = phase
        self.loadKind = loadKind; self.experimentID = experimentID
    }
}
public struct ReferenceMeasurement: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public let fieldID: String
    public let rawValue: Double
    public let referenceValue: Double
    public let unit: String
    public let meaning: String
    public let source: String
    public let measuredAt: Date
    public init(id: UUID = UUID(), fieldID: String, rawValue: Double, referenceValue: Double, unit: String,
                meaning: String, source: String, measuredAt: Date = Date()) {
        self.id = id; self.fieldID = fieldID; self.rawValue = rawValue; self.referenceValue = referenceValue
        self.unit = unit; self.meaning = meaning; self.source = source; self.measuredAt = measuredAt
    }
}

public struct InterfaceSnapshot: Codable, Sendable, Identifiable {
    public let schemaVersion: Int
    /// A random document identifier, never a hardware identifier.
    public let id: UUID
    public let capturedAt: Date
    public let context: InterfaceContext
    public var title: String
    public let nodes: [InterfaceNode]
    public let fields: [InterfaceField]
    public let notices: [String]
    /// Only known built-in names from a completed walk. Legacy captures provide no negative evidence.
    public let absentProbes: [InterfaceProbe]?
    public var observations: [FieldObservation]
    public var references: [ReferenceMeasurement]
    /// Live, boot-local continuity only. Registry identifiers must never enter a document.
    package var liveEntryIDs: [String: UInt64] = [:]
    private enum CodingKeys: String, CodingKey {
        case schemaVersion, id, capturedAt, context, title, nodes, fields, notices, absentProbes, observations, references
    }
    public init(id: UUID = UUID(), capturedAt: Date = Date(), context: InterfaceContext, title: String = "Interface capture",
                nodes: [InterfaceNode], fields: [InterfaceField], notices: [String] = [],
                observations: [FieldObservation] = [], references: [ReferenceMeasurement] = [],
                absentProbes: [InterfaceProbe]? = nil) {
        schemaVersion = 1; self.id = id; self.capturedAt = capturedAt; self.context = context; self.title = title
        self.nodes = nodes; self.fields = fields; self.notices = notices; self.observations = observations; self.references = references
        self.absentProbes = absentProbes
    }
    public func jsonData() throws -> Data {
        try validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        guard data.count <= 16_000_000 else { throw InterfaceError.invalid("Snapshot exceeds 16 MB. Retain fewer observations before saving.") }
        return data
    }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 16_000_000 else { throw InterfaceError.invalid("Snapshot exceeds 16 MB.") }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let result = try decoder.decode(Self.self, from: data); try result.validate(); return result
    }
    public func validate() throws {
        guard schemaVersion == 1, nodes.count <= 1024, fields.count <= 20_000,
              observations.count <= 500_000, references.count <= 10_000,
              Set(fields.map(\.id)).count == fields.count, Set(nodes.map(\.id)).count == nodes.count else {
            throw InterfaceError.invalid("Unsupported or oversized interface snapshot.")
        }
        try InterfacePrivacy.check([title, context.model, context.chip, context.osVersion, context.build].compactMap { $0 } + notices)
        let nodeIDs = Set(nodes.map(\.id)), fieldIDs = Set(fields.map(\.id))
        if let absentProbes {
            guard Set(absentProbes).count == absentProbes.count,
                  absentProbes.allSatisfy({ InterfaceExplorer.knownProperties[$0] != nil }),
                  absentProbes.count == missingProperties.count else {
                throw InterfaceError.invalid("Invalid field or value.")
            }
        }
        for node in nodes { try InterfacePrivacy.check([node.id, node.service, node.registryClass, node.scope] + node.ancestry) }
        for field in fields {
            guard nodeIDs.contains(field.nodeID), InterfacePrivacy.safeKey(field.key),
                  field.value.number == nil || field.value.numeric != nil,
                  field.value.count == nil || (0...10_000_000).contains(field.value.count!) else {
                throw InterfaceError.invalid("Invalid field or value.")
            }
            try InterfacePrivacy.check([field.id, field.nodeID, field.key, field.parentKey, field.unit, field.source, field.meaning].compactMap { $0 })
            for evidence in field.evidence { try InterfacePrivacy.check([evidence.detail, evidence.source]) }
        }
        for row in observations {
            guard row.value.isFinite, fieldIDs.contains(row.fieldID) else { throw InterfaceError.invalid("Invalid observation.") }
            try InterfacePrivacy.check([row.phase])
        }
        for row in references {
            guard row.rawValue.isFinite, row.referenceValue.isFinite, fieldIDs.contains(row.fieldID), !row.unit.isEmpty,
                  !row.meaning.isEmpty, !row.source.isEmpty else { throw InterfaceError.invalid("Invalid reference measurement.") }
            try InterfacePrivacy.check([row.unit, row.meaning, row.source])
        }
    }
}

public enum InterfaceError: Error, LocalizedError, Sendable {
    case invalid(String)
    public var errorDescription: String? { switch self { case .invalid(let message): message } }
}

public enum InterfacePrivacy {
    public static func safeKey(_ text: String) -> Bool {
        let normalized = text.lowercased().filter { $0.isLetter || $0.isNumber }
        return text.count <= 240 && !["serial", "uuid", "udid", "uniqueid", "macaddress", "ipaddress", "networkaddress", "ssid", "username", "hostname", "filepath", "mountpoint", "rawlog", "deviceidentifier"].contains(where: normalized.contains)
    }
    public static func check(_ strings: [String]) throws {
        let patterns = [#"(?i)(/Users/|/Volumes/|/home/|[A-Z]:\\|file://|https?://)"#,
                        #"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"#,
                        #"(?i)\b(?:[0-9a-f]{2}[:-]){5}[0-9a-f]{2}\b"#,
                        #"\b(?:\d{1,3}\.){3}\d{1,3}\b"#]
        for text in strings {
            guard text.count <= 4096, !text.unicodeScalars.contains(where: { $0.value < 32 && $0 != "\n" && $0 != "\t" }),
                  !patterns.contains(where: { text.range(of: $0, options: .regularExpression) != nil }) else {
                throw InterfaceError.invalid("Remove paths, device or network identifiers, URLs and raw logs from this document.")
            }
        }
    }
}
