// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
import Sibyl

private func sibylField(_ key: String = "Sample", value: InterfaceValue = .numeric(0), counter: Bool = false) -> InterfaceField {
    .init(id: "node." + key, nodeID: "node", key: key, value: value, source: "Fixture", isCounter: counter)
}
private func sibylSnapshot(_ fields: [InterfaceField], observations: [FieldObservation] = [], references: [ReferenceMeasurement] = []) -> InterfaceSnapshot {
    .init(context: .init(model: "Mac15,1", chip: "Apple M3", osVersion: "15.0", build: "24A335"),
          nodes: [.init(id: "node", service: "Fixture", registryClass: "Fixture", scope: "Fixture")],
          fields: fields, observations: observations, references: references)
}

@Test func sibylRoundTripPreservesZeroMissingAndLargeCounters() throws {
    let fields = [sibylField("Zero"), sibylField("Missing", value: .numeric(nil)),
                  sibylField("Counter", value: .init(kind: .integer, number: "18446744073709551615"), counter: true)]
    let result = try InterfaceSnapshot.decode(sibylSnapshot(fields).jsonData())
    #expect(result.fields[0].value.numeric == 0)
    #expect(result.fields[1].value.kind == .unavailable)
    #expect(result.fields[2].value.number == "18446744073709551615")
}

@Test func sibylRejectsSensitiveKeysDuplicateFieldsAndPaths() throws {
    #expect(!InterfacePrivacy.safeKey("DeviceSerialNumber"))
    #expect(!InterfacePrivacy.safeKey("ConnectionUUID"))
    #expect(!InterfacePrivacy.safeKey("WiFiSSID"))
    #expect(InterfacePrivacy.safeKey("ConnectionCount"))
    #expect(throws: (any Error).self) { try sibylSnapshot([sibylField("SerialNumber")]).validate() }
    let duplicated = sibylField()
    #expect(throws: (any Error).self) { try sibylSnapshot([duplicated, duplicated]).validate() }
    #expect(throws: (any Error).self) { try InterfacePrivacy.check(["/Users/example/private.txt"]) }
    #expect(throws: (any Error).self) { try InterfacePrivacy.check(["aa:bb:cc:dd:ee:ff"]) }
    #expect(throws: (any Error).self) { try InterfacePrivacy.check(["192.168.1.2"]) }
}

@Test func sibylUnknownFieldDoesNotAcquireInventedMeaning() {
    #expect(SemanticInference.candidates(field: sibylField("XQ7")).isEmpty)
    let named = SemanticInference.candidates(field: sibylField("TotalCount", counter: true))
    #expect(named.count == 1)
    #expect(named.first?.confidence == .low)
    #expect(named.first?.unit == nil)
}

@Test func sibylHistoricalResetPreventsMonotonicCandidate() {
    let field = sibylField(counter: true)
    let date = Date()
    let rising = (0..<6).map { FieldObservation(fieldID: field.id, value: Double($0), date: date.addingTimeInterval(Double($0))) }
    #expect(SemanticInference.candidates(field: field, history: rising).contains { $0.evidence.first?.kind == .historical })
    let reset = rising + [.init(fieldID: field.id, value: 0, date: date.addingTimeInterval(6))]
    #expect(!SemanticInference.candidates(field: field, history: reset).contains { $0.evidence.first?.kind == .historical })
}

@Test func sibylReferenceFitRequiresVariationAndFivePairs() {
    let field = sibylField()
    let references = (1...6).map { ReferenceMeasurement(fieldID: field.id, rawValue: Double($0) * 1000, referenceValue: Double($0),
                                                       unit: "V", meaning: "Reference voltage", source: "Bench meter") }
    let fit = SemanticInference.fit(references)
    #expect(abs((fit?.slope ?? 0) - 0.001) < 1e-10)
    #expect(fit?.rSquared == 1)
    #expect(SemanticInference.fit(Array(references.prefix(4))) == nil)
    #expect(SemanticInference.fit(Array(repeating: references[0], count: 6)) == nil)
    let candidate = SemanticInference.candidates(field: field, references: references)
    #expect(candidate.first?.confidence == .moderate)
    #expect(candidate.first?.unit == "V")
}

@Test func sibylLoadCorrelationRequiresRecoveryAndExcludesCumulativeCounters() {
    let field = sibylField()
    let values: [(String, Double)] = Array(repeating: ("baseline", 10), count: 3) +
        Array(repeating: ("load", 25), count: 5) + Array(repeating: ("recovery", 11), count: 3)
    let rows = values.enumerated().map { FieldObservation(fieldID: field.id, value: $0.element.1,
                                                         date: Date(timeIntervalSince1970: Double($0.offset)), phase: $0.element.0) }
    #expect(SemanticInference.candidates(field: field, history: rows).contains { $0.evidence.first?.kind == .controlledResponse })
    #expect(!SemanticInference.candidates(field: sibylField(counter: true), history: rows).contains { $0.evidence.first?.kind == .controlledResponse })
    #expect(!SemanticInference.candidates(field: field, history: Array(rows.prefix(8))).contains { $0.evidence.first?.kind == .controlledResponse })
}

@Test func sibylLoadRequiresExplicitConfirmationBeforeAnyHardwareWork() async {
    do { _ = try await LoadExperiment.run(seconds: 5, confirmed: false); Issue.record("An unconfirmed experiment ran.") }
    catch { #expect(error.localizedDescription.contains("Confirm")) }
    do { _ = try await LoadExperiment.run(seconds: 31, confirmed: true); Issue.record("An unbounded experiment ran.") }
    catch { #expect(error.localizedDescription.contains("5 to 30")) }
}
