// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Homura
import Testing
@testable import Susuwatari

private func sampleLatency(_ ms: Double) -> DriveLatency {
    .init(meanMS: ms, p50MS: ms, p95MS: ms, p99MS: ms)
}

private func accessResult(_ mode: DriveTestMode, bytes: UInt64 = 4_194_304, policy: String? = nil,
                          operations: Int? = nil, write: DriveLatency = sampleLatency(2),
                          read: DriveLatency = sampleLatency(1)) -> DriveTestResult {
    let metrics = DriveAccessMetrics(mode: mode, operations: operations ?? Int(bytes / 4096), write: write, read: read)
    return DriveTestResult(volumeName: "Fixture", fileSystem: "apfs", connection: "USB", bytes: bytes,
                           writeSeconds: 3, syncSeconds: 0.1, readSeconds: 2,
                           cachePolicy: policy ?? mode.cachePolicy, metrics: metrics)
}

private func temporaryHistory() -> DriveTestHistory {
    .init(url: FileManager.default.temporaryDirectory.appendingPathComponent("drive-history-\(UUID()).json"))
}

@Test func driveHistoryPreservesLegacySequentialAndNewMeasurements() throws {
    let history = temporaryHistory()
    defer { try? history.deleteAll() }
    let legacy = """
        {"version":1,"results":[{"id":"00000000-0000-0000-0000-000000000001","date":0,
        "volumeName":"Fixture","fileSystem":"apfs","connection":"USB","bytes":268435456,
        "writeSeconds":1,"syncSeconds":0.1,"readSeconds":1,"cachePolicy":"legacy","verified":true}]}
        """
    try Data(legacy.utf8).write(to: history.url)
    let sequential = try #require(try history.load().first)
    #expect(sequential.mode == .sequential && sequential.metrics == nil)
    #expect(DriveTestComparison(baseline: sequential, candidate: sequential).readLatencyChangePercent == nil)
    try history.save([sequential, accessResult(.random), accessResult(.latency)])
    let results = try history.load()
    #expect(results.count == 3 && results.last?.id == sequential.id)
    #expect(results.first { $0.mode == .random }?.metrics?.operations == 1024)
    #expect(results.first { $0.mode == .latency }?.metrics?.write.p99MS == 2)
}

@Test func driveHistoryRejectsInconsistentAccessMetrics() throws {
    let history = temporaryHistory()
    defer { try? history.deleteAll() }
    let invalidRead = accessResult(.latency, read: .init(meanMS: 1, p50MS: 1, p95MS: 3, p99MS: 2))
    for result in [invalidRead, accessResult(.random, write: sampleLatency(-1)),
                   accessResult(.random, read: sampleLatency(.infinity)), accessResult(.random, operations: 1023),
                   accessResult(.latency, bytes: 16_777_216), accessResult(.sequential, bytes: 268_435_456),
                   accessResult(.random, policy: DriveTestMode.latency.cachePolicy)] {
        #expect(throws: DriveTestError.self) { try history.save([result]) }
    }
    struct Fixture: Encodable { let version = 1; let results: [DriveTestResult] }
    try JSONEncoder().encode(Fixture(results: [invalidRead])).write(to: history.url)
    #expect(throws: DriveTestError.self) { try history.load() }
}

@Test func driveComparisonRequiresMatchingModesAndUsesMeanLatency() {
    let baseline = accessResult(.random)
    let other = accessResult(.latency, policy: baseline.cachePolicy)
    let mixed = DriveTestComparison(baseline: baseline, candidate: other)
    #expect(!mixed.comparable && mixed.writeChangePercent == nil && mixed.readLatencyChangePercent == nil)
    let candidate = accessResult(.random, write: .init(meanMS: 1, p50MS: 0.5, p95MS: 2, p99MS: 3),
                                 read: sampleLatency(1.5))
    let comparison = DriveTestComparison(baseline: baseline, candidate: candidate)
    #expect(comparison.writeLatencyChangePercent == -50)
    #expect(comparison.readLatencyChangePercent == 50)
    let zero = accessResult(.random, read: sampleLatency(0))
    #expect(DriveTestComparison(baseline: zero, candidate: candidate).readLatencyChangePercent == nil)
}
