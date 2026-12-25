// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Darwin
import Testing
@testable import Susuwatari
import Homura

@Test func storageTestSpaceReserveAndComparison() {
    #expect(DriveTest.reserveBytes(capacity: 10_000_000_000) == 1_073_741_824)
    #expect(DriveTest.reserveBytes(capacity: 100_000_000_000) == 5_000_000_000)
    #expect(DriveTest.hasSpace(available: 100, bytes: 40, reserve: 60))
    #expect(!DriveTest.hasSpace(available: 99, bytes: 40, reserve: 60))
    #expect(!DriveTest.hasSpace(available: 0, bytes: UInt64.max, reserve: 1))
    let a = storageTestResult(write: 1, sync: 1, read: 1)
    let b = storageTestResult(write: 0.5, sync: 0.5, read: 0.5)
    let comparison = DriveTestComparison(baseline: a, candidate: b)
    #expect(comparison.writeChangePercent == 100)
    #expect(comparison.readChangePercent == 100)
    #expect(a.writeMBps == Double(a.bytes) / 2 / 1_000_000)
    #expect(!DriveTestComparison(baseline: a, candidate: storageTestResult(bytes: 2_048)).comparable)
    #expect(DriveTestComparison(baseline: a, candidate: storageTestResult(policy: "cached")).readChangePercent == nil)
}

@Test func storageTestRejectsChangedMountIdentity() {
    var info = statfs()
    info.f_fsid.val = (12, 34)
    info.f_flags = UInt32(MNT_LOCAL)
    let identity = DriveMountIdentity(device: 7, fsid0: 12, fsid1: 34, source: "", physicalMedia: [42])
    #expect(identity.matches(info, device: 7))
    #expect(!identity.matches(info, device: 8))
    info.f_fsid.val.1 = 35
    #expect(!identity.matches(info, device: 7))
    info.f_fsid.val.1 = 34
    info.f_flags |= UInt32(MNT_RDONLY)
    #expect(!identity.matches(info, device: 7))
    info.f_flags = 0
    #expect(!identity.matches(info, device: 7))
}

@Test func storageTestCleanupStaysOnPinnedDirectory() throws {
    try withStorageTestRoot { rootURL, fd in
        let directory = try DriveTestDirectory(root: fd, name: ".makkuroscope-test-pinned")
        let writer = try directory.createFile()
        #expect(Darwin.write(writer, "data", 4) == 4)
        close(writer)
        let moved = rootURL.appendingPathComponent("moved", isDirectory: true)
        let original = rootURL.appendingPathComponent("volume", isDirectory: true)
        try FileManager.default.moveItem(at: original, to: moved)
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
        let untouched = original.appendingPathComponent("user-data.txt")
        try Data("keep".utf8).write(to: untouched)
        try directory.cleanup()
        #expect(try Data(contentsOf: untouched) == Data("keep".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)
    }
}

@Test func storageTestRefusesExistingFilesAndReplacements() throws {
    try withStorageTestRoot { rootURL, fd in
        let directory = try DriveTestDirectory(root: fd, name: ".makkuroscope-test-replacement")
        let writer = try directory.createFile()
        close(writer)
        #expect(throws: DriveTestError.self) { try directory.createFile() }
        #expect(throws: DriveTestError.self) { try DriveTestDirectory(root: fd, name: ".makkuroscope-test-replacement") }
        let folder = rootURL.appendingPathComponent("volume/.makkuroscope-test-replacement")
        try FileManager.default.moveItem(at: folder.appendingPathComponent("test-data.bin"), to: folder.appendingPathComponent("original.bin"))
        let replacement = folder.appendingPathComponent("test-data.bin")
        try Data("user data".utf8).write(to: replacement)
        #expect(throws: DriveTestError.self) { try directory.openReader() }
        #expect(throws: DriveTestError.self) { try directory.cleanup() }
        #expect(try Data(contentsOf: replacement) == Data("user data".utf8))
        #expect(throws: DriveTestError.self) { try DriveTestDirectory(root: fd, name: "../escape") }
    }
}

@Test func storageTestPinsLiveFileAcrossAllocationAndModeChanges() throws {
    try withStorageTestRoot { _, root in
        let directory = try DriveTestDirectory(root: root, name: ".makkuroscope-test-allocation")
        let writer = try directory.createFile()
        #expect(try directory.remainingAllocation(for: 4) == 4)
        #expect(Darwin.write(writer, "data", 4) == 4)
        #expect(fchmod(writer, 0o400) == 0)
        close(writer)
        #expect(try directory.remainingAllocation(for: 4) == 0)
        let reader = try directory.openReader()
        close(reader)
        try directory.cleanup()
        try directory.cleanup()
        #expect(throws: DriveTestError.self) { try directory.createFile() }
    }
}

@Test func storageTestRandomAccessAndLatencyVerifyEveryBlock() throws {
    for mode in [DriveTestMode.random, .latency] {
        try withStorageTestRoot { rootURL, fd in
            let directory = try DriveTestDirectory(root: fd, name: ".makkuroscope-test-access")
            let bytes = mode.allowedSizes[0]
            let timing = try DriveTest.perform(directory: directory, bytes: bytes, mode: mode,
                cancellation: .init(), progress: { _ in }, validate: {})
            let metrics = try #require(timing.metrics)
            #expect(metrics.mode == mode && metrics.operations == Int(bytes / 4096))
            for samples in [metrics.read, metrics.write] {
                #expect(samples.meanMS > 0 && samples.p50MS <= samples.p95MS && samples.p95MS <= samples.p99MS)
            }
            let result = DriveTestResult(volumeName: "Fixture", fileSystem: "apfs", connection: "USB",
                bytes: bytes, writeSeconds: timing.write, syncSeconds: timing.sync, readSeconds: timing.read, metrics: metrics)
            #expect(result.writeIOPS == Double(metrics.operations) / (timing.write + timing.sync))
            #expect(result.readIOPS == Double(metrics.operations) / timing.read)
            #expect(result.mode == mode && result.cachePolicy == mode.cachePolicy)
            try directory.cleanup()
            #expect(try FileManager.default.contentsOfDirectory(atPath: rootURL.appendingPathComponent("volume").path).isEmpty)
        }
    }
}

@Test func storageTestAccessCancellationAndReadbackFailure() throws {
    for cancel in [true, false] {
        try withStorageTestRoot { _, root in
            let directory = try DriveTestDirectory(root: root, name: ".makkuroscope-test-interrupt")
            let parent = directory.descriptor
            let token = DriveTestCancellation()
            do {
                _ = try DriveTest.perform(directory: directory, bytes: DriveTestMode.random.allowedSizes[0],
                    mode: .random, cancellation: token, progress: { progress in
                        guard progress.completedBytes == 0 else { return }
                        if cancel && progress.phase == .writing { token.cancel() }
                        if !cancel && progress.phase == .reading {
                            let writer = openat(parent, "test-data.bin", O_WRONLY | O_NOFOLLOW)
                            if writer >= 0 {
                                var marker: UInt8 = 255
                                _ = pwrite(writer, &marker, 1, 0)
                                _ = fsync(writer)
                                close(writer)
                            }
                        }
                    }, validate: {})
                Issue.record("An interrupted or corrupt test must not produce measurements.")
            } catch let error as DriveTestError {
                #expect(error.message.contains(cancel ? "cancelled" : "verification failed"))
            }
            try directory.cleanup()
        }
    }
}

@Test func storageTestLatencyRanksUseCompletedOperations() throws {
    let ms = try DriveLatency.summarize((1...100).reversed().map(Double.init))
    #expect(ms.meanMS == 50.5)
    #expect(ms.p50MS == 50 && ms.p95MS == 95 && ms.p99MS == 99)
    #expect(throws: DriveTestError.self) { try DriveLatency.summarize([]) }
}

@Test func storageTestReadsAndVerifiesTemporaryData() throws {
    try withStorageTestRoot { rootURL, fd in
        let directory = try DriveTestDirectory(root: fd, name: ".makkuroscope-test-readback")
        let timings = try DriveTest.perform(directory: directory, bytes: 1_048_576,
            cancellation: .init(), progress: { _ in }, validate: {})
        #expect(timings.write > 0)
        #expect(timings.sync >= 0)
        #expect(timings.read > 0)
        try directory.cleanup()
        #expect(try FileManager.default.contentsOfDirectory(atPath: rootURL.appendingPathComponent("volume").path).isEmpty)
    }
}

@Test func storageTestCancellationCleansOnlyGeneratedData() throws {
    try withStorageTestRoot { rootURL, fd in
        let token = DriveTestCancellation()
        let directory = try DriveTestDirectory(root: fd, name: ".makkuroscope-test-cancel")
        let keep = rootURL.appendingPathComponent("volume/user-data.txt")
        try Data("keep".utf8).write(to: keep)
        #expect(throws: DriveTestError.self) {
            try DriveTest.perform(directory: directory, bytes: 1_048_576, cancellation: token,
                progress: { if $0.phase == .writing { token.cancel() } }, validate: {})
        }
        try directory.cleanup()
        #expect(try Data(contentsOf: keep) == Data("keep".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: rootURL.appendingPathComponent("volume").path) == ["user-data.txt"])
    }
}

@Test func storageTestDetectsReadbackCorruption() throws {
    try withStorageTestRoot { _, fd in
        let directory = try DriveTestDirectory(root: fd, name: ".makkuroscope-test-corrupt")
        let descriptor = directory.descriptor
        #expect(throws: DriveTestError.self) {
            try DriveTest.perform(directory: directory, bytes: 1_048_576, cancellation: .init(), progress: { update in
                if update.phase == .reading && update.completedBytes == 0 {
                    let writer = openat(descriptor, "test-data.bin", O_WRONLY | O_NOFOLLOW)
                    if writer >= 0 {
                        var changed: UInt8 = 255 // The first offset byte is zero.
                        _ = pwrite(writer, &changed, 1, 0)
                        _ = fsync(writer)
                        close(writer)
                    }
                }
            }, validate: {})
        }
        try directory.cleanup()
    }
}

@Test func storageTestHistoryRoundtripDeletionAndInvalidData() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MakkuroScope-history-test-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let history = DriveTestHistory(url: root.appendingPathComponent("history.json"))
    let result = storageTestResult()
    try history.save([result])
    #expect(try history.load().map(\.id) == [result.id])
    let data = try String(contentsOf: history.url, encoding: .utf8)
    #expect(!data.contains("mountPath"))
    #expect(!data.contains("physicalMedia"))
    try Data("{\"version\":99,\"results\":[]}".utf8).write(to: history.url)
    #expect(throws: DriveTestError.self) { try history.load() }
    try history.deleteAll()
    #expect(try history.load().isEmpty)
}

private func storageTestResult(bytes: UInt64 = DriveTest.allowedSizes[0], write: Double = 1, sync: Double = 0.1, read: Double = 1,
                               policy: String = DriveTest.cachePolicy) -> DriveTestResult {
    DriveTestResult(volumeName: "Test", fileSystem: "apfs", connection: "USB", bytes: bytes,
        writeSeconds: write, syncSeconds: sync, readSeconds: read, cachePolicy: policy)
}

private func withStorageTestRoot(_ body: (URL, Int32) throws -> Void) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("MakkuroScope-drive-test-" + UUID().uuidString)
    let volume = root.appendingPathComponent("volume", isDirectory: true)
    try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let fd = open(volume.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    guard fd >= 0 else { throw DriveTestError("Cannot open test fixture") }
    defer { close(fd) }
    try body(root, fd)
}
