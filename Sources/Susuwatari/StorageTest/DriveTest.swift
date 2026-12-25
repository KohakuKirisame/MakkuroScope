// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Darwin

public struct DriveTestResult: Codable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let volumeName: String
    public let fileSystem: String
    public let connection: String
    public let bytes: UInt64
    public let writeSeconds: Double
    public let syncSeconds: Double
    public let readSeconds: Double
    public let cachePolicy: String
    public let verified: Bool
    // Absent in sequential runs, including existing version 1 history.
    public let metrics: DriveAccessMetrics?
    public var mode: DriveTestMode { metrics?.mode ?? .sequential }
    public var writeIOPS: Double? { metrics.map { Double($0.operations) / (writeSeconds + syncSeconds) } }
    public var readIOPS: Double? { metrics.map { Double($0.operations) / readSeconds } }
    public var writeMBps: Double { Double(bytes) / (writeSeconds + syncSeconds) / 1_000_000 }
    public var readMBps: Double { Double(bytes) / readSeconds / 1_000_000 }

    public init(id: UUID = UUID(), date: Date = Date(), volumeName: String, fileSystem: String, connection: String,
                bytes: UInt64, writeSeconds: Double, syncSeconds: Double, readSeconds: Double,
                cachePolicy: String? = nil, verified: Bool = true, metrics: DriveAccessMetrics? = nil) {
        self.id = id; self.date = date; self.volumeName = volumeName; self.fileSystem = fileSystem
        self.connection = connection; self.bytes = bytes; self.writeSeconds = writeSeconds
        self.syncSeconds = syncSeconds; self.readSeconds = readSeconds
        self.cachePolicy = cachePolicy ?? (metrics?.mode ?? .sequential).cachePolicy
        self.verified = verified; self.metrics = metrics
    }
}

public struct DriveTestProgress: Sendable {
    public enum Phase: String, Sendable {
        case preparing = "Preparing", seeding = "Preparing test data", writing = "Writing"
        case syncing = "Synchronizing", reading = "Reading and verifying", cleaning = "Cleaning up"
    }
    public let phase: Phase
    public let completedBytes: UInt64
    public let totalBytes: UInt64
    let hasSeed: Bool

    init(phase: Phase, completedBytes: UInt64, totalBytes: UInt64, hasSeed: Bool = false) {
        self.phase = phase; self.completedBytes = completedBytes
        self.totalBytes = totalBytes; self.hasSeed = hasSeed
    }

    public var fraction: Double {
        let fraction = Double(completedBytes) / Double(max(1, totalBytes))
        return switch phase {
        case .preparing: 0
        case .seeding: 0.1 * fraction
        case .writing: hasSeed ? 0.10 + 0.35 * fraction : 0.45 * fraction
        case .syncing: 0.45
        case .reading: 0.50 + 0.45 * fraction
        case .cleaning: 0.95
        }
    }
}

public final class DriveTestCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public func cancel() { lock.withLock { cancelled = true } }
    public var isCancelled: Bool { lock.withLock { cancelled } }
    func check() throws {
        if isCancelled { throw DriveTestError("Test cancelled. No result was recorded.") }
    }
}

public enum DriveTest {
    public static let allowedSizes: [UInt64] = [256 * 1_024 * 1_024, 1_024 * 1_024 * 1_024, 4 * 1_024 * 1_024 * 1_024]
    public static let cachePolicy = "F_NOCACHE + F_FULLFSYNC; 8 MiB random blocks with block index; full read-back verification"

    public static func reserveBytes(capacity: UInt64) -> UInt64 { max(1_024 * 1_024 * 1_024, capacity / 20) }

    public static func hasSpace(available: UInt64, bytes: UInt64, reserve: UInt64) -> Bool {
        available >= reserve && available - reserve >= bytes
    }

    /// Only call after an explicit user confirmation. A selection is revalidated
    /// immediately before any mutation; all mutations are relative to its pinned FD.
    public static func run(volume: DriveVolume, bytes: UInt64, mode: DriveTestMode = .sequential,
                           cancellation: DriveTestCancellation,
                           progress: @escaping @Sendable (DriveTestProgress) -> Void) throws -> DriveTestResult {
        guard mode.allowedSizes.contains(bytes) else { throw DriveTestError("Choose a supported size for this test mode.") }
        return try run(volume: volume, bytes: bytes, mode: mode, cancellation: cancellation, progress: progress,
                       readUntil: nil, check: {})
    }

    public static let readLoadBytes: UInt64 = 8 * 1_024 * 1_024

    /// One private block is written and synchronized once. Each uncached pass
    /// verifies the same data. The experiment never produces a throughput record.
    public static func runReadLoad(volume: DriveVolume, confirmed: Bool, until deadline: ContinuousClock.Instant,
                                   check: () throws -> Void) throws {
        guard confirmed else { throw DriveTestError("Confirm the selected workload before starting.") }
        guard deadline > .now, deadline <= ContinuousClock.now.advanced(by: .seconds(30)) else {
            throw DriveTestError("The load interval expired before sampling finished.")
        }
        _ = try run(volume: volume, bytes: readLoadBytes, mode: .sequential, cancellation: .init(), progress: { _ in },
                    readUntil: deadline, check: check)
    }

    private static func run(volume: DriveVolume, bytes: UInt64, mode: DriveTestMode, cancellation: DriveTestCancellation,
                            progress: @escaping @Sendable (DriveTestProgress) -> Void,
                            readUntil: ContinuousClock.Instant?, check: () throws -> Void) throws -> DriveTestResult {
        try cancellation.check()
        try check()
        progress(.init(phase: .preparing, completedBytes: 0, totalBytes: bytes))
        let root = open(volume.mountPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw DriveTestError("The selected volume is no longer accessible. Refresh the volume list.") }
        defer { close(root) }
        try DriveVolumes.validate(volume, root: root)
        let reserve = reserveBytes(capacity: volume.capacityBytes)
        try requireSpace(root: root, bytes: bytes, reserve: reserve)
        try cancellation.check()
        try check()
        if let readUntil, ContinuousClock.now >= readUntil {
            throw DriveTestError("The load interval expired before sampling finished.")
        }
        let identity = UUID()
        let directory = try DriveTestDirectory(root: root, name: ".makkuroscope-test-" + identity.uuidString)
        let timings: DriveTimings
        do {
            timings = try perform(directory: directory, bytes: bytes, mode: mode, cancellation: cancellation,
                                      progress: progress, readUntil: readUntil) {
                try check()
                try DriveVolumes.validatePinned(volume, root: root)
                try requireSpace(root: root, bytes: directory.remainingAllocation(for: bytes), reserve: reserve)
            }
        } catch {
            progress(.init(phase: .cleaning, completedBytes: 0, totalBytes: bytes))
            do { try directory.cleanup() }
            catch let cleanupError {
                throw DriveTestError(error.localizedDescription + "\n" + cleanupError.localizedDescription)
            }
            throw error
        }
        progress(.init(phase: .cleaning, completedBytes: bytes, totalBytes: bytes))
        try directory.cleanup()
        try cancellation.check()
        return DriveTestResult(id: identity, volumeName: volume.name, fileSystem: volume.fileSystem,
            connection: volume.connection, bytes: bytes, writeSeconds: timings.write,
            syncSeconds: timings.sync, readSeconds: timings.read, metrics: timings.metrics)
    }

    static func requireSpace(root: Int32, bytes: UInt64, reserve: UInt64) throws {
        var information = statfs()
        guard fstatfs(root, &information) == 0 else { throw drivePOSIX("Read free space") }
        let available = UInt64(information.f_bavail) * UInt64(information.f_bsize)
        guard hasSpace(available: available, bytes: bytes, reserve: reserve) else {
            throw DriveTestError("Insufficient free space. The test reserves at least 1 GiB or 5% of the volume, whichever is larger.")
        }
    }

    /// Internal seam for temporary-directory tests. Production always supplies the
    /// strict physical-volume validator above, and cannot opt out of uncached I/O.
    static func perform(directory: DriveTestDirectory, bytes: UInt64, mode: DriveTestMode = .sequential,
                        cancellation: DriveTestCancellation,
                        progress: @escaping @Sendable (DriveTestProgress) -> Void,
                        readUntil: ContinuousClock.Instant? = nil,
                        validate: () throws -> Void) throws -> DriveTimings {
        if mode != .sequential {
            return try performAccess(directory: directory, bytes: bytes, mode: mode, cancellation: cancellation,
                                     progress: progress, validate: validate)
        }
        let blockSize = 8 * 1_024 * 1_024
        let block = UnsafeMutableRawPointer.allocate(byteCount: blockSize, alignment: 4_096)
        let readBlock = UnsafeMutableRawPointer.allocate(byteCount: blockSize, alignment: 4_096)
        defer { block.deallocate(); readBlock.deallocate() }
        arc4random_buf(block, blockSize)
        try cancellation.check()
        try validate()
        let writer = try directory.createFile()
        var writerOpen = true
        defer { if writerOpen { close(writer) } }
        guard fcntl(writer, F_NOCACHE, 1) == 0 else { throw drivePOSIX("Enable uncached writes") }
        var completed: UInt64 = 0
        var previousReport = ContinuousClock.now
        let writeStart = ContinuousClock.now
        progress(.init(phase: .writing, completedBytes: 0, totalBytes: bytes))
        while completed < bytes {
            try cancellation.check()
            try validate()
            if let readUntil, ContinuousClock.now >= readUntil {
                throw DriveTestError("The load interval expired before sampling finished.")
            }
            let count = Int(min(UInt64(blockSize), bytes - completed))
            block.storeBytes(of: completed, as: UInt64.self)
            var offset = 0
            while offset < count {
                try cancellation.check()
                let written = Darwin.write(writer, block.advanced(by: offset), count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw drivePOSIX("Write test data") }
                offset += written
            }
            completed += UInt64(count)
            if previousReport.duration(to: .now) >= .milliseconds(100) || completed == bytes {
                progress(.init(phase: .writing, completedBytes: completed, totalBytes: bytes))
                previousReport = .now
            }
        }
        let writeSeconds = seconds(writeStart.duration(to: .now))
        try cancellation.check()
        try validate()
        progress(.init(phase: .syncing, completedBytes: bytes, totalBytes: bytes))
        let syncStart = ContinuousClock.now
        guard fcntl(writer, F_FULLFSYNC) == 0 else { throw drivePOSIX("Synchronize test data to storage; this device must support F_FULLFSYNC") }
        let syncSeconds = seconds(syncStart.duration(to: .now))
        try cancellation.check()
        writerOpen = false
        guard close(writer) == 0 else { throw drivePOSIX("Close test writer") }
        try validate()
        let reader = try directory.openReader()
        defer { close(reader) }
        guard fcntl(reader, F_NOCACHE, 1) == 0 else { throw drivePOSIX("Enable uncached reads") }
        completed = 0
        progress(.init(phase: .reading, completedBytes: 0, totalBytes: bytes))
        let readStart = ContinuousClock.now
        if let readUntil, readStart >= readUntil {
            throw DriveTestError("The load interval expired before sampling finished.")
        }
        while completed < bytes {
            try cancellation.check()
            try validate()
            let count = Int(min(UInt64(blockSize), bytes - completed))
            var offset = 0
            while offset < count {
                try cancellation.check()
                let received = Darwin.read(reader, readBlock.advanced(by: offset), count - offset)
                if received < 0 && errno == EINTR { continue }
                guard received > 0 else { throw DriveTestError("Read-back failed or the test file ended early. " + (received < 0 ? String(cString: strerror(errno)) : "")) }
                offset += received
            }
            block.storeBytes(of: completed, as: UInt64.self)
            guard memcmp(block, readBlock, count) == 0 else { throw DriveTestError("Read-back verification failed. No performance result was recorded.") }
            completed += UInt64(count)
            if previousReport.duration(to: .now) >= .milliseconds(100) || completed == bytes {
                progress(.init(phase: .reading, completedBytes: completed, totalBytes: bytes))
                previousReport = .now
            }
            if completed == bytes, let readUntil, ContinuousClock.now < readUntil {
                guard lseek(reader, 0, SEEK_SET) == 0 else { throw drivePOSIX("Rewind test file") }
                completed = 0
            }
        }
        let readSeconds = seconds(readStart.duration(to: .now))
        try cancellation.check()
        try validate()
        guard writeSeconds > 0, syncSeconds >= 0, readSeconds > 0 else { throw DriveTestError("The timing interval was invalid.") }
        return DriveTimings(write: writeSeconds, sync: syncSeconds, read: readSeconds, metrics: nil)
    }

    static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}

/// A private, exclusive test directory. Never resolves the original mount path for
/// writes or cleanup, never follows symlinks, and never recursively removes content.
final class DriveTestDirectory {
    let root: Int32
    let descriptor: Int32
    let name: String
    private let directoryIdentity: stat
    // exFAT can assign a different file number on first allocation. Keep the
    // exclusive creation handle alive even after the caller closes its writer.
    private var pinnedFile: Int32 = -1
    private var cleaned = false
    private let filename = "test-data.bin"

    init(root: Int32, name: String) throws {
        guard name.hasPrefix(".makkuroscope-test-"), !name.contains("/"), !name.contains("..") else {
            throw DriveTestError("Invalid temporary directory name.")
        }
        self.root = root; self.name = name
        guard mkdirat(root, name, 0o700) == 0 else { throw drivePOSIX("Create private test directory") }
        let descriptor = openat(root, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            // Do not remove a path whose identity could not be established.
            throw DriveTestError("Could not open the new test folder. Inspect '\(name)' on the selected volume.")
        }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else { close(descriptor); throw drivePOSIX("Read test directory identity") }
        self.descriptor = descriptor; directoryIdentity = metadata
    }

    deinit {
        if pinnedFile >= 0 { close(pinnedFile) }
        close(descriptor)
    }

    func createFile() throws -> Int32 {
        guard !cleaned, pinnedFile < 0 else { throw DriveTestError("A test file has already been created.") }
        let fd = openat(descriptor, filename, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw drivePOSIX("Create exclusive test file") }
        pinnedFile = fd
        let writer = fcntl(fd, F_DUPFD_CLOEXEC, 0)
        guard writer >= 0 else { throw drivePOSIX("Create exclusive test file") }
        return writer
    }

    func openReader() throws -> Int32 {
        let fd = openat(descriptor, filename, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw drivePOSIX("Reopen test file") }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, matchesPinnedFile(metadata) else {
            close(fd); throw DriveTestError("The temporary test file changed identity.")
        }
        return fd
    }

    func remainingAllocation(for bytes: UInt64) throws -> UInt64 {
        guard pinnedFile >= 0 else { return bytes }
        var metadata = stat()
        guard fstat(pinnedFile, &metadata) == 0, metadata.st_size >= 0 else { throw drivePOSIX("Read test file identity") }
        return bytes - min(bytes, UInt64(metadata.st_size))
    }

    func cleanup() throws {
        if cleaned { return }
        let message = "Automatic cleanup could not safely finish. The folder '\(name)' may remain on the selected volume; remove it manually after reconnecting."
        if pinnedFile >= 0 {
            var current = stat()
            if fstatat(descriptor, filename, &current, AT_SYMLINK_NOFOLLOW) == 0 {
                guard matchesPinnedFile(current), unlinkat(descriptor, filename, 0) == 0 else { throw DriveTestError(message) }
            } else if errno != ENOENT { throw DriveTestError(message) }
            close(pinnedFile)
            pinnedFile = -1
        }
        var current = stat()
        if fstatat(root, name, &current, AT_SYMLINK_NOFOLLOW) == 0 {
            guard same(directoryIdentity, current), unlinkat(root, name, AT_REMOVEDIR) == 0 else { throw DriveTestError(message) }
        } else if errno != ENOENT { throw DriveTestError(message) }
        cleaned = true
    }

    private func matchesPinnedFile(_ candidate: stat) -> Bool {
        var original = stat()
        return pinnedFile >= 0 && fstat(pinnedFile, &original) == 0
            && original.st_mode & S_IFMT == S_IFREG && original.st_nlink == 1
            && same(original, candidate)
    }

    private func same(_ a: stat, _ b: stat) -> Bool {
        a.st_dev == b.st_dev && a.st_ino == b.st_ino && (a.st_mode & S_IFMT) == (b.st_mode & S_IFMT)
    }
}

func drivePOSIX(_ operation: String) -> DriveTestError {
    DriveTestError(operation + ": " + String(cString: strerror(errno)))
}
