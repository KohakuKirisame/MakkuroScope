// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Susuwatari

public struct DriveTestComparison: Sendable {
    public let baseline: DriveTestResult
    public let candidate: DriveTestResult
    public var comparable: Bool {
        baseline.verified && candidate.verified && baseline.bytes == candidate.bytes && baseline.cachePolicy == candidate.cachePolicy
    }
    public var writeChangePercent: Double? { change(baseline.writeMBps, candidate.writeMBps) }
    public var readChangePercent: Double? { change(baseline.readMBps, candidate.readMBps) }

    public init(baseline: DriveTestResult, candidate: DriveTestResult) {
        self.baseline = baseline; self.candidate = candidate
    }

    private func change(_ old: Double, _ new: Double) -> Double? {
        guard comparable, old.isFinite, old > 0, new.isFinite, new >= 0 else { return nil }
        return (new / old - 1) * 100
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
        DriveTest.allowedSizes.contains(result.bytes) && result.verified
            && result.writeSeconds.isFinite && result.writeSeconds > 0
            && result.syncSeconds.isFinite && result.syncSeconds >= 0
            && result.readSeconds.isFinite && result.readSeconds > 0
            && result.writeMBps.isFinite && result.readMBps.isFinite
            && result.date.timeIntervalSince1970.isFinite && !result.cachePolicy.isEmpty
    }
}
