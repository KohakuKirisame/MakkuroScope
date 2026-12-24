// SPDX-License-Identifier: AGPL-3.0-only
import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import ScopeCore
import Sibyl
import Susuwatari
import Rebellion

@MainActor @Observable
final class ExplorerModel {
    static let shared = ExplorerModel()
    static private(set) var activeExperiment: ExplorerModel?
    var current: InterfaceSnapshot? { didSet { rebuildRows() } }
    var selection: MeaningRow.ID?
    private(set) var revealRequest = 0
    private var meanings: [FieldSchema: FieldMeaning] = [:]
    private var rows: [MeaningRow] = []
    private(set) var counts: [MeaningFilter: Int] = [:]
    private(set) var visibleRows: [MeaningRow] = []
    private(set) var services = ["All services"]
    var captures: [InterfaceSnapshotSummary] = []
    var records: [CompatibilityRecord] = []
    var comparison: InterfaceComparison?
    var comparisonBefore: InterfaceSnapshot?
    var comparisonAfter: InterfaceSnapshot?
    var probes: [InterfaceProbe] = []
    var busy = false
    var experimentRunning = false
    var progress: LoadExperimentProgress?
    var message: String?
    var title = "Interface capture"
    var search = "" { didSet { applyFilters() } }
    var service = "All services" { didSet { applyFilters() } }
    var filter = MeaningFilter.all { didSet { applyFilters() } }
    var referenceValue = ""
    var referenceUnit = ""
    var referenceMeaning = ""
    var referenceSource = ""
    var draftCapability = ""
    var draftStatus = CompatibilityStatus.unverified
    var draftSource = tr("Local observation")
    var draftEvidence = ""
    var editingRecord: CompatibilityRecord?
    private let store = RebellionStore()
    private var experiment: Task<Void, Never>?

    var selectedRow: MeaningRow? { visibleRows.first { $0.id == selection } }
    var selectedField: InterfaceField? { selectedRow?.field }

    private func rebuildRows() {
        guard let current else { return }
        let nodes = Dictionary(uniqueKeysWithValues: current.nodes.map { ($0.id, $0) })
        rows = current.fields.compactMap { field in
            guard let node = nodes[field.nodeID] else { return nil }
            return MeaningRow(field: field, node: node, context: current.context, meanings: meanings)
        }
        rows += current.missingProperties.map(MeaningRow.init)
        services = ["All services"] + Set(rows.map(\.service)).union(current.nodes.map(\.service)).sorted()
        if !services.contains(service) { service = "All services" }
        applyFilters()
    }

    func applyFilters() {
        var totals: [MeaningFilter: Int] = [:]
        visibleRows = rows.filter { row in
            guard (service == "All services" || service == row.service), row.matches(search) else { return false }
            totals[.all, default: 0] += 1
            if let status = row.status { totals[status, default: 0] += 1 }
            return filter == .all || filter == row.status
        }
        counts = totals
        if !visibleRows.contains(where: { $0.id == selection }) { selection = visibleRows.first?.id }
    }

    func revealField(_ fieldID: String) {
        search = ""; service = "All services"; filter = .all
        selection = .observed(fieldID)
        revealRequest += 1
    }

    func setMeaning(_ meaning: FieldMeaning?, for schema: FieldSchema) async throws {
        let target = selection
        meanings = try await store.setMeaning(meaning, for: schema)
        rebuildRows()
        if filter == .unknown || filter == .labeled {
            filter = meaning == nil ? .unknown : .labeled
        }
        if visibleRows.contains(where: { $0.id == target }) { selection = target }
    }

    var candidates: [SemanticCandidate] {
        guard let field = selectedField, let current else { return [] }
        var history = current.observations
        if let before = comparisonBefore, before.id != current.id, current.continuousFieldIDs(with: before).contains(field.id),
           let previous = before.fields.first(where: { $0.id == field.id }), let value = previous.value.numeric {
            history.append(.init(fieldID: field.id, value: value, date: before.capturedAt))
        }
        return SemanticInference.candidates(field: field, history: history, references: current.references,
                                            scope: current.context.label + " · " + field.nodeID)
    }
    func refresh(_ snapshot: Snapshot) {
        guard !busy && !experimentRunning else { return }
        busy = true; message = nil
        let named = probes
        Task {
            do {
                let result = try await Task.detached(priority: .utility) { try InterfaceExplorer.capture(snapshot: snapshot, extraProbes: named) }.value
                adopt(result)
                title = result.title
            } catch { message = error.localizedDescription }
            busy = false
        }
    }
    func readMeanings() async {
        do { meanings = try await store.meanings(); rebuildRows() }
        catch { message = error.localizedDescription }
    }
    func readLibrary() async {
        do { captures = try await store.list(); records = try await store.compatibility() }
        catch { message = error.localizedDescription }
    }
    func save() {
        guard var snapshot = current else { return }
        snapshot.title = title
        Task {
            do { try await store.save(snapshot); current = snapshot; await readLibrary(); message = "Snapshot saved locally." }
            catch { message = error.localizedDescription }
        }
    }
    func load(_ id: UUID) {
        Task {
            do {
                let snapshot = try await store.load(id)
                open(snapshot)
                message = "Saved capture opened. Refresh to collect this Mac."
            } catch { message = error.localizedDescription }
        }
    }
    private func open(_ snapshot: InterfaceSnapshot) {
        search = ""; service = "All services"; filter = .all; selection = nil
        current = snapshot; title = snapshot.title
    }
    func delete(_ id: UUID) {
        Task {
            do { try await store.delete(id); await readLibrary() }
            catch { message = error.localizedDescription }
        }
    }
    func compare(_ before: UUID, _ after: UUID) {
        Task {
            do {
                let a = try await store.load(before), b = try await store.load(after)
                comparisonBefore = a; comparisonAfter = b
                comparison = await Task.detached(priority: .utility) { InterfaceDiff.compare(before: a, after: b) }.value
            } catch { message = error.localizedDescription }
        }
    }
    func importDocument(compatibility: Bool = false) {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                guard let size = values.fileSize, size <= 16_000_000 else { throw InterfaceError.invalid(tr("Choose a JSON document below 16 MB.")) }
                let data = try Data(contentsOf: url)
                if compatibility {
                    let count = try await store.importCompatibility(data)
                    message = "Imported \(count) compatibility records."
                } else {
                    let snapshot = try await store.importSnapshot(data)
                    open(snapshot)
                    message = "Snapshot imported locally."
                }
                await readLibrary()
            } catch { message = error.localizedDescription }
        }
    }
    func exportCurrent() {
        guard var current else { return }
        current.title = title
        do { try write(current.jsonData(), name: "interface-snapshot.json") }
        catch { message = error.localizedDescription }
    }
    func exportComparison(_ format: RebellionFormat) {
        guard let comparison else { return }
        do { try write(CompatibilityReport.export(comparison, format: format), name: "interface-comparison." + suffix(format)) }
        catch { message = error.localizedDescription }
    }
    func exportRecords(_ rows: [CompatibilityRecord], format: RebellionFormat) {
        do { try write(CompatibilityReport.export(rows, format: format), name: "compatibility." + suffix(format)) }
        catch { message = error.localizedDescription }
    }
    func addReference() {
        guard let field = selectedField, let raw = field.value.numeric, let measured = Double(referenceValue), measured.isFinite else {
            message = "Select a numeric field and enter a finite reference value."; return
        }
        guard var snapshot = current else { return }
        snapshot.references.append(.init(fieldID: field.id, rawValue: raw, referenceValue: measured,
                                         unit: referenceUnit, meaning: referenceMeaning, source: referenceSource))
        do {
            try snapshot.validate(); current = snapshot
            message = "Reference pair added. Save the capture to retain it. Five varying pairs are required for calibration."
        } catch { message = error.localizedDescription }
    }
    func removeReference(_ id: UUID) { current?.references.removeAll { $0.id == id } }
    func beginExperiment(kind: LoadKind, seconds: Int, volume: DriveVolume?) {
        guard !busy, !experimentRunning, Self.activeExperiment == nil, !DriveTestModel.shared.running else {
            message = "Wait for the running test to finish before starting another."; return
        }
        Self.activeExperiment = self
        experimentRunning = true; message = nil; progress = nil
        let named = probes
        experiment = Task { [self] in
            do {
                let result = try await LoadExperiment.run(kind: kind, seconds: seconds, confirmed: true, volume: volume, extraProbes: named) { [weak self] value in
                    await self?.updateProgress(value)
                }
                adopt(result); title = result.title
                message = "Experiment complete. Inspect field evidence and save the capture to retain the observations."
            } catch is CancellationError { message = "Experiment cancelled." }
            catch { message = error.localizedDescription }
            experimentRunning = false; progress = nil; experiment = nil; Self.activeExperiment = nil
        }
    }
    private func updateProgress(_ value: LoadExperimentProgress) { progress = value }
    private func adopt(_ snapshot: InterfaceSnapshot) {
        var result = snapshot
        if let prior = current, prior.context == result.context {
            let ids = result.continuousFieldIDs(with: prior)
            result.references += prior.references.filter { ids.contains($0.fieldID) }
            let observations = prior.fields.compactMap { field -> FieldObservation? in
                guard let value = field.value.numeric, ids.contains(field.id) else { return nil }
                return .init(fieldID: field.id, value: value, date: prior.capturedAt)
            }
            let history = prior.observations.filter { ids.contains($0.fieldID) } + observations
            result.observations = history.suffix(max(0, 120_000 - result.observations.count)) + result.observations
            if let selectedField, !ids.contains(selectedField.id) { selection = nil }
        }
        current = result
    }
    func cancelExperiment() { experiment?.cancel() }
    func stopExperimentForTermination() async {
        experiment?.cancel()
        await experiment?.value
    }
    func prepareRecord(_ record: CompatibilityRecord? = nil) {
        editingRecord = record
        draftCapability = record?.capability ?? selectedField?.id ?? ""
        draftStatus = record?.status ?? .unverified
        draftSource = record?.source ?? "Local observation"
        draftEvidence = record?.evidence ?? ""
    }
    func saveRecord() {
        guard let context = editingRecord?.context ?? current?.context else { message = "Capture or import a snapshot first."; return }
        let record = CompatibilityRecord(id: editingRecord?.id ?? UUID(), capability: draftCapability, context: context,
                                         status: draftStatus, source: draftSource, evidence: draftEvidence,
                                         snapshotID: editingRecord?.snapshotID ?? current?.id)
        Task {
            do { try await store.upsert(record); await readLibrary(); editingRecord = nil; draftCapability = ""; draftEvidence = ""; message = "Compatibility evidence saved." }
            catch { message = error.localizedDescription }
        }
    }
    func deleteRecord(_ id: UUID) {
        Task {
            do { try await store.deleteCompatibility(id); await readLibrary() }
            catch { message = error.localizedDescription }
        }
    }
    private func suffix(_ format: RebellionFormat) -> String { format == .text ? "txt" : format.rawValue }
    private func write(_ data: Data, name: String) throws {
        let panel = NSSavePanel(); panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try data.write(to: url, options: .atomic); message = "Report exported."
    }
}
