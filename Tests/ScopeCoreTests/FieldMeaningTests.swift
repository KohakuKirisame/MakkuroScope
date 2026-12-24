// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
@testable import Sibyl
import Rebellion

private let meaningContext = InterfaceContext(model: "Mac15,1", chip: "Apple M3", osVersion: "15.0", build: "24A335")
private let meaningNode = InterfaceNode(id: "registry.AppleSmartBattery.1", service: "AppleSmartBattery",
                                        registryClass: "BatteryDriver", scope: "Fixture")

private func meaningField(_ key: String, on node: InterfaceNode = meaningNode,
                          value: InterfaceValue = .numeric(0), meaning: String? = nil) -> InterfaceField {
    .init(id: node.id + "." + key, nodeID: node.id, key: key, value: value, source: "Fixture", meaning: meaning)
}

@Test func missingKnownPropertiesAreSeparateFromReadingsAndDiffs() throws {
    let absent = [InterfaceProbe(service: "AppleSmartBattery", key: "CycleCount"),
                  InterfaceProbe(service: "AppleHDMIPortController", key: "HDMI_HPD")]
    let field = meaningField("Voltage", meaning: "Battery voltage")
    let prior = InterfaceSnapshot(context: meaningContext, nodes: [meaningNode], fields: [field])
    let now = InterfaceSnapshot(context: meaningContext, nodes: [meaningNode], fields: [field], absentProbes: absent)
    let reopened = try InterfaceSnapshot.decode(now.jsonData())
    #expect(prior.missingProperties.isEmpty)
    #expect(reopened.fields.count == 1)
    #expect(reopened.fields.first?.value.numeric == 0)
    #expect(reopened.missingProperties.map(\.id) == absent)
    #expect(reopened.missingProperties.map(\.servicePresent) == [true, false])
    #expect(reopened.missingProperties.first?.meaning == "Battery cycle count")
    #expect(InterfaceDiff.compare(before: prior, after: reopened).changes.isEmpty)
}

@Test func missingPropertiesRequireRecognizedUnobservedProbesInScope() throws {
    let second = InterfaceNode(id: "registry.AppleSmartBattery.2", service: "AppleSmartBattery",
                               registryClass: "BatteryDriver", scope: "Other instance")
    for probe in [InterfaceProbe(service: "AppleSmartBattery", key: "Voltage"),
                  InterfaceProbe(service: "IOUSBHostDevice", key: "Voltage"),
                  InterfaceProbe(service: "AppleSmartBattery", key: "Mystery")] {
        let conflicting = InterfaceSnapshot(context: meaningContext, nodes: [meaningNode, second],
            fields: [meaningField("Voltage", on: second)], absentProbes: [probe])
        #expect(conflicting.missingProperties.isEmpty)
        #expect(throws: (any Error).self) { try conflicting.validate() }
    }
}

@Test func meaningScopeIgnoresInstanceOrdinalsButSeparatesTypesClassesAndBuilds() throws {
    let second = InterfaceNode(id: "registry.AppleSmartBattery.2", service: "AppleSmartBattery",
                               registryClass: "BatteryDriver", scope: "Other instance")
    let other = InterfaceNode(id: second.id, service: second.service, registryClass: "OtherDriver", scope: second.scope)
    let updated = InterfaceContext(model: meaningContext.model, chip: meaningContext.chip, osVersion: "15.0", build: "24B101")
    let key = "Properties.Unknown"
    let schema = try #require(FieldSchema(context: meaningContext, node: meaningNode, field: meaningField(key)))
    #expect(schema == FieldSchema(context: meaningContext, node: second, field: meaningField(key, on: second)))
    #expect(schema != FieldSchema(context: meaningContext, node: other, field: meaningField(key, on: other)))
    #expect(schema != FieldSchema(context: updated, node: meaningNode, field: meaningField(key)))
    #expect(schema != FieldSchema(context: meaningContext, node: meaningNode, field: meaningField(key, value: .init(kind: .boolean, boolean: false))))
    #expect(FieldSchema(context: meaningContext, node: meaningNode, field: meaningField(key, value: .numeric(nil))) == nil)
    #expect(FieldSchema(context: meaningContext, node: meaningNode, field: meaningField(key, meaning: "Reported")) == nil)
}

@Test func localMeaningsPersistEditAndClearWithoutChangingExportOrInference() async throws {
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    let store = RebellionStore(directory: path)
    let field = meaningField("Q7")
    let snapshot = InterfaceSnapshot(context: meaningContext, nodes: [meaningNode], fields: [field])
    let schema = try #require(FieldSchema(context: meaningContext, node: meaningNode, field: field))
    let custom = try FieldMeaning(quantity: .custom, customName: "  Local hypothesis  ", unit: " mV ")
    #expect(custom.customName == "Local hypothesis")
    #expect(custom.unit == "mV")
    try await store.save(snapshot)
    try await store.setMeaning(custom, for: schema)
    let reopened = RebellionStore(directory: path)
    let labels = try await reopened.meanings()
    #expect(labels[schema] == custom)
    let exported = try await reopened.exportSnapshot(snapshot.id)
    #expect(exported == (try snapshot.jsonData()))
    #expect(SemanticInference.candidates(field: field).isEmpty)
    let edited = try FieldMeaning(quantity: .temperature)
    let updated = try await reopened.setMeaning(edited, for: schema)
    #expect(updated[schema]?.quantity == .temperature)
    #expect(updated[schema]?.unit == nil)
    try await reopened.setMeaning(nil, for: schema)
    let remaining = try await store.meanings()
    #expect(remaining.isEmpty)
    #expect(throws: (any Error).self) { try FieldMeaning(quantity: .custom, customName: "  ") }
    #expect(throws: (any Error).self) { try FieldMeaning(quantity: .custom, customName: "/Users/example") }
}

@Test func registryObservationsRequireContinuousLiveEntries() throws {
    let field = meaningField("Q7")
    var first = InterfaceSnapshot(context: meaningContext, nodes: [meaningNode], fields: [field])
    first.liveEntryIDs[meaningNode.id] = 123456789
    var next = first
    #expect(first.continuousFieldIDs(with: next) == [field.id])
    next.liveEntryIDs[meaningNode.id] = 9999
    #expect(first.continuousFieldIDs(with: next).isEmpty)
    let data = try first.jsonData()
    #expect(!String(decoding: data, as: UTF8.self).contains("123456789"))
    let reopened = try InterfaceSnapshot.decode(data)
    #expect(first.continuousFieldIDs(with: reopened).isEmpty)
}

@Test func familyHintsLeaveThePhysicalSensorMeaningOpenForLocalLabels() throws {
    let inferred = InterfaceField(id: "measurements.smc.Tp01", nodeID: "measurements", key: "smc.Tp01",
        value: .numeric(41), unit: "°C", source: "SMC", meaning: "CPU family",
        evidence: [.init(kind: .fieldName, detail: "Family hint", source: "SMC")])
    let node = InterfaceNode(id: "measurements", service: "MakkuroScope", registryClass: "Typed readings", scope: "Fixture")
    #expect(inferred.needsInterpretation)
    #expect(FieldSchema(context: meaningContext, node: node, field: inferred) != nil)
    #expect(SemanticInference.candidates(field: inferred).first?.confidence == .low)
}

@Test func lanesAndCapacityAreLevelsWhileDiskOperationsAreCounters() {
    #expect(!InterfaceExplorer.isCounter(service: "IOPortTransportStateDisplayPort", key: "LaneCount"))
    #expect(!InterfaceExplorer.isCounter(service: "IOAccelerator", key: "PerformanceStatistics.In use system memory (bytes)"))
    #expect(InterfaceExplorer.isCounter(service: "IOBlockStorageDriver", key: "Statistics.Operations (Read)"))
}
