// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// A schema can recur on multiple service instances. Their ordinal and measurements are unrelated.
public struct FieldSchema: Hashable, Codable, Sendable {
    public let context: InterfaceContext
    public let service: String
    public let registryClass: String
    public let key: String
    public let parentKey: String?
    public let kind: InterfaceValueKind
    public let source: String

    public init?(context: InterfaceContext, node: InterfaceNode, field: InterfaceField) {
        guard node.id == field.nodeID, field.needsInterpretation, field.value.kind != .unavailable else { return nil }
        self.context = context
        service = node.service; registryClass = node.registryClass
        key = field.key; parentKey = field.parentKey; kind = field.value.kind; source = field.source
    }
}

/// A user's working hypothesis, stored separately from captured data and instrument evidence.
public struct FieldMeaning: Codable, Equatable, Sendable {
    public enum Quantity: String, Codable, CaseIterable, Sendable {
        case temperature, power, voltage, electricCurrent, energy, frequency, utilization, memoryUse
        case counter, bytes, duration, status, custom
    }
    public let quantity: Quantity
    public let customName: String?
    public let unit: String?

    public init(quantity: Quantity, customName: String? = nil, unit: String? = nil) throws {
        let label = quantity == .custom ? customName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : nil
        let unit = unit?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard label?.isEmpty != true, (label?.count ?? 0) <= 160, unit.count <= 24 else {
            throw InterfaceError.invalid("Use 1–160 characters for a custom meaning and up to 24 for the unit.")
        }
        try InterfacePrivacy.check([label, unit].compactMap { $0 })
        self.quantity = quantity; self.customName = label; self.unit = unit.isEmpty ? nil : unit
    }
}

public struct MissingProperty: Identifiable, Sendable {
    public let id: InterfaceProbe
    public let meaning: String
    public let unit: String?
    public let evidence: String
    public let servicePresent: Bool
}

extension InterfaceSnapshot {
    /// Display once per (service, key), never as a reading on an invented device.
    public var missingProperties: [MissingProperty] {
        guard let absentProbes, !absentProbes.isEmpty else { return [] }
        let services = Dictionary(nodes.map { ($0.id, $0.service) }, uniquingKeysWith: { first, _ in first })
        let available = Set(services.values)
        var absent = Set(absentProbes)
        for field in fields where field.parentKey == nil {
            if let service = services[field.nodeID] { absent.remove(.init(service: service, key: field.key)) }
        }
        return absentProbes.compactMap { probe in
            guard absent.remove(probe) != nil, let known = InterfaceExplorer.knownProperties[probe] else { return nil }
            return MissingProperty(id: probe, meaning: known.meaning, unit: known.unit, evidence: known.evidence,
                                   servicePresent: available.contains(probe.service))
        }
    }

    /// Never join a saved or reordered peripheral by its capture-local position.
    public func continuousFieldIDs(with other: InterfaceSnapshot) -> Set<String> {
        guard context == other.context else { return [] }
        let previous = Dictionary(other.fields.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let nodesByID = Dictionary(other.nodes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let stable = Set(nodes.compactMap { node -> String? in
            guard node == nodesByID[node.id] else { return nil }
            if node.id == "measurements", node.service == "MakkuroScope" { return node.id }
            guard let entry = liveEntryIDs[node.id], entry == other.liveEntryIDs[node.id] else { return nil }
            return node.id
        })
        return Set(fields.compactMap { field in
            guard stable.contains(field.nodeID), let prior = previous[field.id],
                  field.nodeID == prior.nodeID, field.key == prior.key, field.parentKey == prior.parentKey,
                  field.source == prior.source, field.unit == prior.unit, field.value.kind == prior.value.kind else { return nil }
            return field.id
        })
    }
}
