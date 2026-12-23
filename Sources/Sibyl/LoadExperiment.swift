// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import ScopeCore

public struct LoadExperimentProgress: Sendable {
    public let phase: String
    public let elapsedSeconds: Int
    public let totalSeconds: Int
}

public enum LoadExperiment {
    /// Explicit confirmation is required by every caller. This function is never used by routine sampling.
    /// A single cooperative worker computes scalar floating-point arithmetic; there is no disk or network load.
    public static func run(seconds: Int, confirmed: Bool, extraProbes: [InterfaceProbe] = [],
                           progress: @escaping @Sendable (LoadExperimentProgress) async -> Void = { _ in }) async throws -> InterfaceSnapshot {
        guard confirmed else { throw InterfaceError.invalid("Confirm the single-worker CPU load before starting.") }
        guard (5...30).contains(seconds) else { throw InterfaceError.invalid("Choose a load duration from 5 to 30 seconds.") }
        let sampler = SnapshotSampler(pollInventory: false)
        // Establish interval baselines before the three timed baseline observations.
        _ = await sampler.capture()
        var observations: [FieldObservation] = []
        var latest: InterfaceSnapshot?
        let total = seconds + 6
        var elapsed = 0
        func collect(_ phase: String) async throws {
            try Task.checkCancellation()
            try await Task.sleep(for: .seconds(1))
            guard ProcessInfo.processInfo.thermalState != .serious && ProcessInfo.processInfo.thermalState != .critical else {
                throw InterfaceError.invalid("The experiment stopped because macOS reported elevated thermal pressure.")
            }
            let snapshot = await sampler.capture()
            let capture = try InterfaceExplorer.capture(snapshot: snapshot, extraProbes: extraProbes)
            for field in capture.fields {
                if let value = field.value.numeric {
                    observations.append(.init(fieldID: field.id, value: value, date: capture.capturedAt, phase: phase))
                }
            }
            latest = capture
            await progress(.init(phase: phase, elapsedSeconds: elapsed, totalSeconds: total))
            elapsed += 1
        }
        for _ in 0..<3 { try await collect("baseline") }
        let worker = Task.detached(priority: .utility) { () -> Double in
            let clock = ContinuousClock(), deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
            var accumulator = 0.1
            while clock.now < deadline && !Task.isCancelled {
                for index in 1...2048 { accumulator = sin(accumulator + Double(index) * 0.001) + 1.01 }
            }
            return accumulator
        }
        do {
            try await withTaskCancellationHandler {
                for _ in 0..<seconds { try await collect("load") }
            } onCancel: { worker.cancel() }
        } catch { worker.cancel(); _ = await worker.value; throw error }
        worker.cancel()
        _ = await worker.value
        for _ in 0..<3 { try await collect("recovery") }
        guard var result = latest else { throw InterfaceError.invalid("No experiment readings were available.") }
        let fieldIDs = Set(result.fields.map(\.id))
        result.observations = observations.filter { fieldIDs.contains($0.fieldID) }
        result.title = "CPU response · \(seconds)s single worker"
        return result
    }
}
