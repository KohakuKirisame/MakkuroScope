// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
import Sibyl
import Susuwatari

private func loadField(counter: Bool = false) -> InterfaceField {
    .init(id: "fixture.X7", nodeID: "fixture", key: "X7", value: .numeric(0), source: "Fixture", isCounter: counter)
}

private func experiment(_ kind: LoadKind, values: [Double], id: UUID = UUID(), start: Int = 0) -> [FieldObservation] {
    values.enumerated().map { index, value in
        let phase = index < 3 ? "baseline" : (index < values.count - 3 ? "load" : "recovery")
        return FieldObservation(fieldID: "fixture.X7", value: value,
                                date: Date(timeIntervalSince1970: Double(index + start)),
                                phase: phase, loadKind: kind, experimentID: id)
    }
}

private func responses(_ rows: [FieldObservation], counter: Bool = false) -> [SemanticCandidate] {
    SemanticInference.candidates(field: loadField(counter: counter), history: rows)
        .filter { $0.evidence.first?.kind == .controlledResponse }
}

@Test func loadKindsRequireConfirmationAndBoundedDuration() async {
    for kind in LoadKind.allCases {
        do {
            _ = try await LoadExperiment.run(kind: kind, seconds: 5, confirmed: false)
            Issue.record("An unconfirmed workload started.")
        } catch { #expect(error.localizedDescription.contains("Confirm")) }
        for seconds in [4, 31] {
            do {
                _ = try await LoadExperiment.run(kind: kind, seconds: seconds, confirmed: true)
                Issue.record("Invalid load duration accepted.")
            } catch { #expect(error.localizedDescription.contains("5 to 30")) }
        }
    }
    #expect(DriveTest.readLoadBytes == 8 * 1_024 * 1_024)
    do {
        _ = try await LoadExperiment.run(kind: .externalStorage, seconds: 5, confirmed: true)
        Issue.record("Storage workload accepted a missing volume.")
    } catch { #expect(error.localizedDescription.contains("external volume")) }
}

@Test func cancelledExperimentStopsBeforeSampling() async {
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await LoadExperiment.run(kind: .cpu, seconds: 5, confirmed: true)
    }
    do {
        _ = try await task.value
        Issue.record("Cancelled experiment reached the workload.")
    } catch { #expect(error is CancellationError) }
}

@Test func controlledResponsesKeepWorkloadsSeparateAcrossCaptureRoundTrip() throws {
    let values: [Double] = [0, 0, 0, 11, 12, 12, 12, 11, 1, 0, 0]
    var rows = [FieldObservation]()
    for (index, kind) in LoadKind.allCases.enumerated() {
        rows += experiment(kind, values: values, start: index * 20)
    }
    let capture = InterfaceSnapshot(context: .init(model: nil, chip: nil, osVersion: "Fixture", build: nil),
                                    nodes: [.init(id: "fixture", service: "Fixture", registryClass: "Fixture", scope: "Fixture")],
                                    fields: [loadField()], observations: rows)
    let decoded = try InterfaceSnapshot.decode(capture.jsonData())
    #expect(decoded.observations == rows)
    let candidates = responses(decoded.observations)
    #expect(candidates.count == LoadKind.allCases.count)
    for kind in LoadKind.allCases {
        #expect(candidates.contains { $0.meaning.contains(kind.label) && $0.confidence == .low && $0.unit == nil })
    }
    let latest = SemanticInference.latestResponses(in: decoded)
    #expect(latest.count == 1)
    #expect(latest.first?.kind == .externalStorage)
    #expect(latest.first?.baseline == 0)
    #expect(latest.first?.load == 11.6)
}

@Test func loadEvidenceRejectsStitchedRunsSpikesNoiseAndMissingRecovery() {
    let values: [Double] = [10, 10, 10, 20, 20, 20, 20, 20, 10, 10, 10]
    let a = experiment(.gpu, values: values), b = experiment(.gpu, values: values)
    #expect(responses(Array(a.prefix(8) + b.suffix(3))).isEmpty)
    let c = experiment(.memory, values: values, id: a[0].experimentID!)
    #expect(responses(Array(a.prefix(8) + c.suffix(3))).isEmpty)
    #expect(responses(experiment(.cpu, values: [1, 1, 1, 1, 1, 100, 1, 1, 1, 1, 1])).isEmpty)
    #expect(responses(experiment(.gpu, values: [0, 30, 0, 20, 20, 20, 20, 20, 10, 10, 10])).isEmpty)
    #expect(responses(experiment(.memory, values: [0, 0, 0, 9, 9, 9, 9, 9, 9, 9, 9])).isEmpty)
    let falling = experiment(.memory, values: [20, 20, 20, 5, 5, 5, 5, 5, 20, 20, 20])
    #expect(responses(falling).first?.meaning.contains("Falls") == true)
}

@Test func storageCounterEvidenceComparesRatesAndRejectsResets() {
    let rows = experiment(.externalStorage, values: [0, 1, 2, 12, 22, 32, 42, 52, 53, 54, 55])
    #expect(responses(rows, counter: true).first?.meaning.contains("Counter rate rises") == true)
    #expect(responses(rows).isEmpty)
    let constant = experiment(.externalStorage, values: Array(0...10).map(Double.init))
    #expect(responses(constant, counter: true).isEmpty)
    let reset = experiment(.externalStorage, values: [0, 1, 2, 12, 22, 32, 42, 52, 0, 1, 2])
    #expect(responses(reset, counter: true).isEmpty)
}

@Test func unknownFieldsNeedSynchronizedWithinLoadVariationForSemanticMatches() {
    let run = UUID()
    let values: [Double] = [1, 1, 1, 10, 14, 11, 12, 13, 1, 1, 1]
    let unknown = experiment(.gpu, values: values, id: run)
    func anchor(_ values: [Double], id: UUID, start: Int = 0, field: String = "measurements.gpu") -> [FieldObservation] {
        experiment(.gpu, values: values, id: id, start: start).map {
            .init(fieldID: field, value: $0.value * 5, date: $0.date, phase: $0.phase,
                  loadKind: $0.loadKind, experimentID: $0.experimentID)
        }
    }
    let complete = responses(unknown + anchor(values, id: run))
    #expect(complete.first?.meaning == "Possible indicator of GPU utilization")
    #expect(complete.first?.confidence == .low)
    #expect(complete.first?.unit == nil)
    #expect(complete.first?.evidence.last?.detail.contains("Spearman") == true)
    let step = anchor([1, 1, 1, 12, 12, 12, 12, 12, 1, 1, 1], id: run)
    let differentTrend = anchor([1, 1, 1, 13, 11, 12, 10, 14, 1, 1, 1], id: run)
    for mismatch in [step, differentTrend, anchor(values, id: UUID()), anchor(values, id: run, start: 1),
                     anchor(values, id: run, field: "measurements.cpu")] {
        #expect(responses(unknown + mismatch).first?.meaning == "Rises under GPU load")
    }
}

@Test func storageCorrelationsUsePairedRatesOnlyWithinPhases() {
    let run = UUID()
    let rates: [Double] = [0, 1, 1, 8, 10, 16, 11, 13, 9, 1, 1]
    var total = 0.0
    let cumulative = rates.map { total += $0; return total }
    let unknown = experiment(.externalStorage, values: cumulative, id: run)
    let throughput = experiment(.externalStorage, values: rates, id: run).map {
        FieldObservation(fieldID: "measurements.disk.read", value: $0.value, date: $0.date, phase: $0.phase,
                         loadKind: $0.loadKind, experimentID: $0.experimentID)
    }
    let match = responses(unknown + throughput, counter: true)
    #expect(match.first?.meaning == "Possible indicator of Disk read throughput")
    #expect(match.first?.unit == nil)
    #expect(match.first?.evidence.last?.detail.contains("8 aligned samples") == true)
}
