// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
import Sibyl
import Rebellion

private let rebellionContext = InterfaceContext(model: "Mac15,1", chip: "Apple M3", osVersion: "15.0", build: "24A335")
private func rebellionField(_ key: String, kind: InterfaceValueKind = .integer, unit: String? = nil, parent: String? = nil) -> InterfaceField {
    .init(id: "node." + key, nodeID: "node", key: key, parentKey: parent,
          value: .init(kind: kind, number: kind == .integer || kind == .real ? "0" : nil), unit: unit, source: "Fixture")
}
private func rebellionSnapshot(_ fields: [InterfaceField], context: InterfaceContext = rebellionContext) -> InterfaceSnapshot {
    .init(context: context, nodes: [.init(id: "node", service: "Fixture", registryClass: "Fixture", scope: "Fixture")], fields: fields)
}

@Test func rebellionDiffKeepsAddRemoveForRenameCandidates() {
    let comparison = InterfaceDiff.compare(before: rebellionSnapshot([rebellionField("ErrorCounter")]),
                                          after: rebellionSnapshot([rebellionField("ErrorCounters")]))
    #expect(comparison.changes.contains { $0.kind == .removed })
    #expect(comparison.changes.contains { $0.kind == .added })
    #expect(comparison.changes.contains { $0.kind == .renameCandidate })
}

@Test func rebellionDiffDetectsTypeStructureUnitAndAvailability() {
    let before = rebellionSnapshot([rebellionField("Voltage", unit: "mV"), rebellionField("Gone"),
                                    rebellionField("Data", kind: .dictionary), rebellionField("Data.a", parent: "Data"),
                                    rebellionField("Reading", kind: .unavailable)])
    let after = rebellionSnapshot([rebellionField("Voltage", kind: .real, unit: "V"), rebellionField("New"),
                                   rebellionField("Data", kind: .dictionary), rebellionField("Data.b", parent: "Data"),
                                   rebellionField("Reading")])
    let kinds = Set(InterfaceDiff.compare(before: before, after: after).changes.map(\.kind))
    #expect(kinds.isSuperset(of: [.added, .removed, .typeChanged, .structureChanged, .suspectedUnitChange, .availabilityChanged]))
}

@Test func rebellionChangingNumbersAloneDoNotEstablishChangedUnits() {
    let first = rebellionField("Quantity")
    let second = InterfaceField(id: first.id, nodeID: first.nodeID, key: first.key, value: .numeric(1000), source: first.source)
    let result = InterfaceDiff.compare(before: rebellionSnapshot([first]), after: rebellionSnapshot([second]))
    #expect(!result.changes.contains { $0.kind == .suspectedUnitChange })
}

@Test func rebellionMatrixNeedsEvidenceAndCompleteScopeForVerified() throws {
    let valid = CompatibilityRecord(capability: "Temperature", context: rebellionContext, status: .verified,
                                    source: "Bench test", evidence: "Compared with a reference thermometer over five points.")
    try valid.validate()
    var missing = valid; missing.evidence = ""
    #expect(throws: (any Error).self) { try missing.validate() }
    missing = valid; missing.context = .init(model: nil, chip: nil, osVersion: "15.0", build: nil)
    #expect(throws: (any Error).self) { try missing.validate() }
    #expect(CompatibilityStatus.allCases.count == 5)
}

@Test func rebellionReportsRoundTripAndProtectCSVFormulas() throws {
    let row = CompatibilityRecord(capability: "=1+1", context: rebellionContext, source: "Fixture", evidence: "Quoted \"reading\", zero is available.")
    let json = try CompatibilityReport.export([row], format: .json)
    #expect(try CompatibilityReport.decode(json).first?.capability == "=1+1")
    let csv = String(decoding: try CompatibilityReport.export([row], format: .csv), as: UTF8.self)
    #expect(csv.contains("\"'=1+1\""))
    #expect(csv.contains("\"\"reading\"\""))
    let text = String(decoding: try CompatibilityReport.export([row], format: .text), as: UTF8.self)
    #expect(text.contains("24A335"))
    #expect(text.contains("Unverified"))
}

@Test func rebellionLocalStoreReadsWithoutCreatingFilesAndPersistsAcrossInstances() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("rebellion-test-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = RebellionStore(directory: directory)
    #expect(try await store.list().isEmpty)
    #expect(try await store.compatibility().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: directory.path))
    let snapshot = rebellionSnapshot([rebellionField("Zero")])
    try await store.save(snapshot)
    let reopened = RebellionStore(directory: directory)
    #expect(try await reopened.load(snapshot.id).fields.first?.value.numeric == 0)
    #expect(try await reopened.list().count == 1)
    let report = CompatibilityRecord(capability: "Zero", context: rebellionContext, source: "Fixture",
                                     evidence: "Zero is available", snapshotID: snapshot.id)
    try await reopened.upsert(report)
    #expect(try await store.compatibility().count == 1)
    let exported = try await store.exportSnapshot(snapshot.id)
    #expect(try await reopened.importSnapshot(exported).id == snapshot.id)
    try await store.deleteCompatibility(report.id)
    try await store.delete(snapshot.id)
    #expect(try await reopened.list().isEmpty)
    #expect(try await reopened.compatibility().isEmpty)
}
