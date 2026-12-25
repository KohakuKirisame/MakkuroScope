// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation

public enum DriveTestMode: String, Codable, CaseIterable, Sendable {
    case sequential, random, latency

    public var allowedSizes: [UInt64] {
        let mib: UInt64 = 1_048_576
        switch self {
        case .sequential: return DriveTest.allowedSizes
        case .random: return [4 * mib, 16 * mib, 64 * mib]
        case .latency: return [mib, 2 * mib, 4 * mib]
        }
    }

    public var cachePolicy: String {
        switch self {
        case .sequential: DriveTest.cachePolicy
        case .random: "4 KiB QD1 · F_NOCACHE · F_FULLFSYNC after all writes"
        case .latency: "4 KiB QD1 · F_NOCACHE · F_FULLFSYNC after each write"
        }
    }
}

public struct DriveLatency: Codable, Sendable {
    public let meanMS: Double
    public let p50MS: Double
    public let p95MS: Double
    public let p99MS: Double

    // Nearest rank over completed requests. The raw samples stay in memory.
    static func summarize(_ samplesMS: [Double]) throws -> Self {
        guard !samplesMS.isEmpty else { throw DriveTestError("The timing interval was invalid.") }
        let sorted = samplesMS.sorted()
        func rank(_ percentile: Int) -> Double { sorted[(sorted.count * percentile - 1) / 100] }
        return Self(meanMS: sorted.reduce(0, +) / Double(sorted.count), p50MS: rank(50),
                    p95MS: rank(95), p99MS: rank(99))
    }
}

public struct DriveAccessMetrics: Codable, Sendable {
    public let mode: DriveTestMode
    public let operations: Int
    public let write: DriveLatency
    public let read: DriveLatency
}

struct DriveTimings {
    let write: Double
    let sync: Double
    let read: Double
    let metrics: DriveAccessMetrics?
}

extension DriveTest {
    /// Overwrite a fully allocated file, then independently shuffle every block
    /// for verification. One outstanding request, no sparse areas or raw device I/O.
    static func performAccess(directory: DriveTestDirectory, bytes: UInt64, mode: DriveTestMode,
                              cancellation: DriveTestCancellation,
                              progress: @escaping @Sendable (DriveTestProgress) -> Void,
                              validate: () throws -> Void) throws -> DriveTimings {
        guard mode != .sequential, mode.allowedSizes.contains(bytes) else {
            throw DriveTestError("Choose a supported size for this test mode.")
        }
        let block = 4096
        let capacity = 1_048_576
        let operations = Int(bytes) / block
        let payload = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: block)
        let actual = UnsafeMutableRawPointer.allocate(byteCount: block, alignment: block)
        defer { payload.deallocate(); actual.deallocate() }

        func report(_ phase: DriveTestProgress.Phase, _ completed: Int) {
            progress(.init(phase: phase, completedBytes: UInt64(completed), totalBytes: bytes, hasSeed: true))
        }
        func synchronize(_ fd: Int32) throws {
            guard fcntl(fd, F_FULLFSYNC) == 0 else {
                throw drivePOSIX("Synchronize test data to storage; this device must support F_FULLFSYNC")
            }
        }

        try cancellation.check()
        try validate()
        let writer = try directory.createFile()
        var writerOpen = true
        defer { if writerOpen { close(writer) } }
        guard fcntl(writer, F_NOCACHE, 1) == 0 else { throw drivePOSIX("Enable uncached writes") }
        report(.seeding, 0)
        for offset in stride(from: 0, to: Int(bytes), by: capacity) {
            try cancellation.check()
            try validate()
            arc4random_buf(payload, capacity)
            try transfer(fd: writer, writing: true, buffer: payload, count: capacity, offset: offset)
            report(.seeding, offset + capacity)
        }
        try cancellation.check()
        try synchronize(writer)
        try validate()
        // The offset tag detects misdirected writes even when a pattern repeats.
        arc4random_buf(payload, capacity)
        func expected(_ offset: Int) -> UnsafeMutableRawPointer {
            let buffer = payload.advanced(by: offset % capacity)
            buffer.storeBytes(of: UInt64(offset), as: UInt64.self)
            return buffer
        }

        var writes = [Double](), reads = [Double]()
        writes.reserveCapacity(operations)
        reads.reserveCapacity(operations)
        var sync = Duration.zero
        var lastUpdate = ContinuousClock.now
        func advance(_ phase: DriveTestProgress.Phase, _ index: Int) throws {
            let now = ContinuousClock.now
            if index == operations || lastUpdate.duration(to: now) >= .milliseconds(100) {
                try validate()
                report(phase, index * block)
                lastUpdate = now
            }
        }

        var order = Array(0..<operations).shuffled()
        report(.writing, 0)
        let writeStart = ContinuousClock.now
        for index in order {
            try cancellation.check()
            let offset = index * block
            let data = expected(offset)
            let start = ContinuousClock.now
            try transfer(fd: writer, writing: true, buffer: data, count: block, offset: offset)
            let written = ContinuousClock.now
            if mode == .latency {
                try synchronize(writer)
                let end = ContinuousClock.now
                sync += written.duration(to: end)
                writes.append(seconds(start.duration(to: end)) * 1000)
            } else {
                writes.append(seconds(start.duration(to: written)) * 1000)
            }
            try advance(.writing, writes.count)
        }
        let writeSeconds = seconds(writeStart.duration(to: .now) - sync)
        try cancellation.check()
        if mode == .random {
            report(.syncing, Int(bytes))
            let start = ContinuousClock.now
            try synchronize(writer)
            sync = start.duration(to: .now)
        }
        writerOpen = false
        guard close(writer) == 0 else { throw drivePOSIX("Close test writer") }

        try cancellation.check()
        try validate()
        let reader = try directory.openReader()
        defer { close(reader) }
        guard fcntl(reader, F_NOCACHE, 1) == 0 else { throw drivePOSIX("Enable uncached reads") }
        order.shuffle()
        report(.reading, 0)
        let readStart = ContinuousClock.now
        for index in order {
            try cancellation.check()
            let offset = index * block
            let start = ContinuousClock.now
            try transfer(fd: reader, writing: false, buffer: actual, count: block, offset: offset)
            reads.append(seconds(start.duration(to: .now)) * 1000)
            guard memcmp(actual, expected(offset), block) == 0 else {
                throw DriveTestError("Read-back verification failed. No performance result was recorded.")
            }
            try advance(.reading, reads.count)
        }
        let readSeconds = seconds(readStart.duration(to: .now))
        try cancellation.check()
        try validate()
        guard writeSeconds > 0, readSeconds > 0 else { throw DriveTestError("The timing interval was invalid.") }
        let metrics = try DriveAccessMetrics(mode: mode, operations: operations,
            write: .summarize(writes), read: .summarize(reads))
        return DriveTimings(write: writeSeconds, sync: seconds(sync), read: readSeconds, metrics: metrics)
    }

    private static func transfer(fd: Int32, writing: Bool, buffer: UnsafeMutableRawPointer,
                                 count: Int, offset: Int) throws {
        var done = 0
        while done < count {
            let ptr = buffer.advanced(by: done)
            let position = off_t(offset + done)
            let n = writing ? Darwin.pwrite(fd, ptr, count - done, position)
                            : Darwin.pread(fd, ptr, count - done, position)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 {
                if writing { throw drivePOSIX("Write test data") }
                throw DriveTestError("Read-back failed or the test file ended early. " +
                                     (n < 0 ? String(cString: strerror(errno)) : ""))
            }
            done += n
        }
    }
}
