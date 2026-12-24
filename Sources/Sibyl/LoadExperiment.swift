// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import ScopeCore
import Susuwatari

public enum LoadKind: String, Codable, Sendable, CaseIterable {
    case cpu, gpu, memory, externalStorage

    public var label: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .externalStorage: "External storage"
        }
    }
}

public struct LoadExperimentProgress: Sendable {
    public let kind: LoadKind
    public let phase: String
    public let elapsedSeconds: Int
    public let totalSeconds: Int
}

public enum LoadExperiment {
    /// Called only from the confirmation dialog, never by routine monitoring.
    public static func run(kind: LoadKind = .cpu, seconds: Int, confirmed: Bool, volume: DriveVolume? = nil,
                           extraProbes: [InterfaceProbe] = [],
                           progress: @escaping @Sendable (LoadExperimentProgress) async -> Void = { _ in }) async throws -> InterfaceSnapshot {
        guard confirmed else { throw InterfaceError.invalid("Confirm the selected workload before starting.") }
        guard (5...30).contains(seconds) else { throw InterfaceError.invalid("Choose a load duration from 5 to 30 seconds.") }
        try checkSafety()
        let workload = try LoadWorkload(kind: kind, volume: volume, confirmed: confirmed)
        let sampler = SnapshotSampler(pollInventory: false)
        _ = await sampler.capture()
        let id = UUID()

        @Sendable func collect(_ phase: String, count: Int, offset: Int, from start: ContinuousClock.Instant,
                               prior: Samples) async throws -> Samples {
            var samples = prior
            await progress(.init(kind: kind, phase: phase, elapsedSeconds: offset, totalSeconds: seconds + 6))
            for tick in 1...count {
                // Capture inside the active interval. Sleeping until a fixed
                // instant prevents collection time from accumulating each tick.
                let due = start.advanced(by: .seconds(tick) - .milliseconds(phase == "load" ? 400 : 0))
                try await Task.sleep(until: due, clock: .continuous)
                try checkSafety()
                let snapshot = await sampler.capture()
                if kind == .memory, let pressure = snapshot.system.memoryPressure, pressure != "normal" {
                    throw InterfaceError.invalid("The memory experiment stopped because memory pressure increased.")
                }
                let capture = try InterfaceExplorer.capture(snapshot: snapshot, extraProbes: extraProbes)
                if phase == "load", ContinuousClock.now >= start.advanced(by: .seconds(count)) {
                    throw InterfaceError.invalid("The load interval expired before sampling finished.")
                }
                samples.append(capture, phase: phase, kind: kind, id: id)
                await progress(.init(kind: kind, phase: phase, elapsedSeconds: offset + tick, totalSeconds: seconds + 6))
            }
            return samples
        }

        let baseline = try await collect("baseline", count: 3, offset: 0, from: .now, prior: Samples())
        try checkSafety()
        // Stop both tasks on error and wait for any in-flight GPU work or
        // external file cleanup before starting recovery or returning.
        let loaded = try await withThrowingTaskGroup(of: Samples?.self) { group in
            let start = ContinuousClock.now
            group.addTask(priority: .utility) {
                try workload.run(until: start.advanced(by: .seconds(seconds)))
                return nil
            }
            group.addTask {
                try await collect("load", count: seconds, offset: 3, from: start, prior: baseline)
            }
            var observations: Samples?
            var failure: (any Error)?
            while let completion = await group.nextResult() {
                switch completion {
                case .success(let samples):
                    if let samples { observations = samples }
                case .failure(let error):
                    group.cancelAll()
                    // Preserve any warning that safe file removal failed.
                    if failure == nil || error is DriveTestError { failure = error }
                }
            }
            if let failure { throw failure }
            guard let observations else { throw InterfaceError.invalid("No experiment readings were available.") }
            return observations
        }
        let samples = try await collect("recovery", count: 3, offset: seconds + 3, from: .now, prior: loaded)
        try checkSafety()
        guard var result = samples.latest else { throw InterfaceError.invalid("No experiment readings were available.") }
        result.observations = samples.observations.filter { samples.stable.contains($0.fieldID) }
        guard !result.observations.isEmpty else { throw InterfaceError.invalid("No experiment readings were available.") }
        result.title = "\(kind.label) response · \(seconds)s"
        return result
    }

    static func checkSafety() throws {
        try Task.checkCancellation()
        switch ProcessInfo.processInfo.thermalState {
        case .nominal, .fair: return
        default: throw InterfaceError.invalid("The experiment stopped because macOS reported elevated thermal pressure.")
        }
    }

    private struct Samples: Sendable {
        var latest: InterfaceSnapshot?
        var stable = Set<String>()
        var observations: [FieldObservation] = []

        mutating func append(_ capture: InterfaceSnapshot, phase: String, kind: LoadKind, id: UUID) {
            if let latest {
                stable.formIntersection(latest.continuousFieldIDs(with: capture))
            } else {
                stable = Set(capture.fields.map(\.id))
            }
            for field in capture.fields where stable.contains(field.id) {
                guard let value = field.value.numeric else { continue }
                observations.append(.init(fieldID: field.id, value: value, date: capture.capturedAt,
                                          phase: phase, loadKind: kind, experimentID: id))
            }
            latest = capture
        }
    }
}
