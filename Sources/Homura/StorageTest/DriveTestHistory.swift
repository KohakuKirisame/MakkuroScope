// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Susuwatari

public struct DriveTestComparison: Sendable {
    public let baseline: DriveTestResult
    public let candidate: DriveTestResult
    public var comparable: Bool {
        baseline.verified && candidate.verified && baseline.mode == candidate.mode
            && baseline.bytes == candidate.bytes && baseline.cachePolicy == candidate.cachePolicy
    }
    public var writeChangePercent: Double? { change(baseline.writeMBps, candidate.writeMBps) }
    public var readChangePercent: Double? { change(baseline.readMBps, candidate.readMBps) }
    public var writeLatencyChangePercent: Double? { change(baseline.metrics?.write.meanMS, candidate.metrics?.write.meanMS) }
    public var readLatencyChangePercent: Double? { change(baseline.metrics?.read.meanMS, candidate.metrics?.read.meanMS) }

    public init(baseline: DriveTestResult, candidate: DriveTestResult) {
        self.baseline = baseline; self.candidate = candidate
    }

    private func change(_ old: Double?, _ new: Double?) -> Double? {
        guard comparable, let old, let new, old.isFinite, old > 0, new.isFinite, new >= 0 else { return nil }
        let percent = (new / old - 1) * 100
        return percent.isFinite ? percent : nil
    }
}

/// Local results contain display names and measured data, without mount paths,
/// hardware identifiers or serial numbers. Deletion never touches tested volumes.
public struct DriveTestHistory: Sendable {
    public static let limit = 100
    public let url: URL

    public init(url: URL? = nil) {
        self.url = url ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MakkuroScope", isDirectory: true).appendingPathComponent("drive-tests.json")
    }

    public func load() throws -> [DriveTestResult] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
        guard size <= 2 * 1_024 * 1_024 else { throw DriveTestError("The local storage-test history is too large to read.") }
        let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: url))
        guard archive.version == 1, archive.results.count <= Self.limit,
              Set(archive.results.map(\.id)).count == archive.results.count,
              archive.results.allSatisfy(Self.valid) else {
            throw DriveTestError("The local storage-test history is invalid or uses an unsupported format.")
        }
        return archive.results.sorted { $0.date > $1.date }
    }

    public func save(_ results: [DriveTestResult]) throws {
        guard results.allSatisfy(Self.valid) else { throw DriveTestError("Invalid storage-test measurements cannot be saved.") }
        let recent = Array(results.sorted { $0.date > $1.date }.prefix(Self.limit))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(Archive(version: 1, results: recent))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func deleteAll() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private struct Archive: Codable { let version: Int; let results: [DriveTestResult] }

    private static func valid(_ result: DriveTestResult) -> Bool {
        guard result.verified, result.mode.allowedSizes.contains(result.bytes),
              result.writeSeconds.isFinite, result.writeSeconds > 0,
              result.syncSeconds.isFinite, result.syncSeconds >= 0,
              result.readSeconds.isFinite, result.readSeconds > 0,
              result.writeMBps.isFinite, result.writeMBps > 0,
              result.readMBps.isFinite, result.readMBps > 0,
              result.date.timeIntervalSince1970.isFinite, !result.cachePolicy.isEmpty else { return false }
        // Version 1 sequential results predate per-operation metrics.
        guard let metrics = result.metrics else {
            return result.mode == .sequential && result.cachePolicy != DriveTestMode.random.cachePolicy
                && result.cachePolicy != DriveTestMode.latency.cachePolicy
        }
        guard metrics.mode != .sequential, metrics.mode == result.mode,
              result.cachePolicy == result.mode.cachePolicy, metrics.operations == Int(result.bytes / 4096),
              let write = result.writeIOPS, write.isFinite, write > 0,
              let read = result.readIOPS, read.isFinite, read > 0 else { return false }
        return valid(metrics.write) && valid(metrics.read)
    }

    private static func valid(_ latency: DriveLatency) -> Bool {
        latency.meanMS.isFinite && latency.meanMS >= 0
            && latency.p50MS.isFinite && latency.p50MS >= 0
            && latency.p95MS.isFinite && latency.p95MS >= latency.p50MS
            && latency.p99MS.isFinite && latency.p99MS >= latency.p95MS
    }
}
