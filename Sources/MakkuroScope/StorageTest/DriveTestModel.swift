// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation
import Susuwatari
import Homura

@MainActor @Observable
final class DriveTestModel {
    static let shared = DriveTestModel()
    private(set) var volumes: [DriveVolume] = []
    var selectedID: String?
    var mode: DriveTestMode = .sequential {
        didSet {
            if mode != oldValue { bytes = mode.allowedSizes[0] }
        }
    }
    var bytes: UInt64 = DriveTestMode.sequential.allowedSizes[0]
    private(set) var results: [DriveTestResult] = []
    private(set) var progress: DriveTestProgress?
    private(set) var running = false
    private(set) var refreshing = false
    private(set) var cancelling = false
    private(set) var status: String?
    private(set) var issue: String?
    private(set) var historyIssue: String?
    private(set) var activeVolume: String?
    var baselineID: UUID?
    var candidateID: UUID?
    @ObservationIgnored var onTestCompleted: ((DriveTestResult) -> Void)?
    @ObservationIgnored private let history = DriveTestHistory()
    @ObservationIgnored private var cancellation: DriveTestCancellation?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var refreshQueued = false
    @ObservationIgnored private var stopping = false
    @ObservationIgnored private var activeRunID: UUID?

    var selected: DriveVolume? { volumes.first { $0.id == selectedID } }
    var hasSpace: Bool {
        guard let selected else { return false }
        return DriveTest.hasSpace(available: selected.availableBytes, bytes: bytes,
                                  reserve: DriveTest.reserveBytes(capacity: selected.capacityBytes))
    }
    var canStart: Bool {
        ExplorerModel.activeExperiment == nil && !stopping && !running && !refreshing
            && historyIssue == nil && mode.allowedSizes.contains(bytes) && hasSpace
    }
    var comparison: DriveTestComparison? {
        guard let baseline = results.first(where: { $0.id == baselineID }),
              let candidate = results.first(where: { $0.id == candidateID }), baseline.id != candidate.id else { return nil }
        return .init(baseline: baseline, candidate: candidate)
    }

    private init() {
        do { results = try history.load() }
        catch { historyIssue = "Cannot read local test history: " + error.localizedDescription }
        selectLatestResult()
    }

    private func selectLatestResult() {
        guard let latest = results.first else { return }
        candidateID = latest.id
        guard comparison?.comparable != true else { return }
        baselineID = results.dropFirst().first {
            DriveTestComparison(baseline: $0, candidate: latest).comparable
        }?.id
    }

    func refresh() {
        guard !stopping, !running else { return }
        guard !refreshing else { refreshQueued = true; return }
        refreshing = true
        Task {
            defer { refreshing = false }
            var result: Result<[DriveVolume], Error>
            // A mount change during enumeration invalidates that scan.
            repeat {
                refreshQueued = false
                result = await Task.detached(priority: .utility) { Result { try DriveVolumes.available() } }.value
                guard !stopping else { return }
            } while refreshQueued
            switch result {
            case .success(let found):
                // A replacement can reuse both the mount path and BSD name.
                selectedID = selected.flatMap { previous in
                    found.first { $0.isSameMount(as: previous) }?.id
                }
                volumes = found
            case .failure(let error):
                volumes = []; selectedID = nil; issue = error.localizedDescription
            }
        }
    }

    func matchesSelection(volume: DriveVolume, bytes: UInt64, mode: DriveTestMode) -> Bool {
        guard let selected else { return false }
        return selected.isSameMount(as: volume) && selected.name == volume.name
            && selected.capacityBytes == volume.capacityBytes && self.bytes == bytes && self.mode == mode
    }

    /// Called only by the explicit confirmation button in the window view.
    func startConfirmed(volume: DriveVolume, bytes: UInt64, mode: DriveTestMode) {
        guard canStart, matchesSelection(volume: volume, bytes: bytes, mode: mode) else {
            issue = "The selection changed. Review the volume and confirm again."; return
        }
        let token = DriveTestCancellation()
        cancellation = token; cancelling = false; running = true; activeVolume = volume.name
        issue = nil; status = nil; progress = nil
        let runID = UUID()
        activeRunID = runID
        task = Task.detached(priority: .utility) { [self] in
            let outcome = Result {
                try DriveTest.run(volume: volume, bytes: bytes, mode: mode, cancellation: token) { update in
                    Task { @MainActor [weak self] in
                        guard let self, self.running, self.activeRunID == runID else { return }
                        self.progress = update
                    }
                }
            }
            await self.finish(outcome)
        }
    }

    func cancel() {
        guard running else { return }
        cancelling = true
        cancellation?.cancel()
    }

    /// App termination should await this before returning .terminateNow. Blocking
    /// filesystem calls finish first, then the pinned directory is cleaned up.
    func stopForTermination() async {
        stopping = true
        let activeTask = task
        cancel()
        await activeTask?.value
    }

    private func finish(_ outcome: Result<DriveTestResult, Error>) {
        running = false; cancelling = false; cancellation = nil; task = nil; activeRunID = nil
        switch outcome {
        case .success(let result):
            onTestCompleted?(result)
            let updated = Array(([result] + results).prefix(DriveTestHistory.limit))
            results = updated
            selectLatestResult()
            do {
                try history.save(updated)
                status = "Completed. Every byte was read back and verified; the temporary files were removed."
            } catch {
                historyIssue = "The result is visible for this session but could not be saved: " + error.localizedDescription
            }
        case .failure(let error): issue = error.localizedDescription
        }
        refresh()
    }

    func delete(_ id: UUID) {
        guard !running, historyIssue == nil else { return }
        let updated = results.filter { $0.id != id }
        do {
            try history.save(updated); results = updated
            if baselineID == id { baselineID = nil }
            if candidateID == id { candidateID = nil }
        } catch { issue = "Could not delete the result: " + error.localizedDescription }
    }

    func deleteAll() {
        guard !running else { return }
        do {
            try history.deleteAll(); results = []; baselineID = nil; candidateID = nil; historyIssue = nil
        } catch { issue = "Could not delete local history: " + error.localizedDescription }
    }
}
