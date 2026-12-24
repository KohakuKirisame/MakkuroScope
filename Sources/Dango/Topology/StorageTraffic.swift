// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import IOKit
import Susuwatari

/// Each key is a session-local IORegistry entry ID. Only rates by USB route are exported.
struct DiskCounters: Sendable {
    let time: TimeInterval
    let read: UInt64
    let written: UInt64
    let readOps: UInt64?
    let writeOps: UInt64?
    let readLatency: UInt64?
    let writeLatency: UInt64?

    func change(from prior: Self, expectedInterval: TimeInterval = SamplingInterval.standard) -> StorageTraffic? {
        let seconds = time - prior.time
        guard seconds > 0, seconds <= SamplingInterval.maximumGap(for: expectedInterval),
              read >= prior.read, written >= prior.written else { return nil }
        func latency(_ now: UInt64?, _ old: UInt64?, _ operations: UInt64?, _ before: UInt64?) -> Double? {
            guard let now, let old, let operations, let before, now >= old, operations > before else { return nil }
            return Double(now - old) / Double(operations - before) / 1e6
        }
        return StorageTraffic(
            seconds: seconds, readMBps: Double(read - prior.read) / seconds / 1e6,
            writeMBps: Double(written - prior.written) / seconds / 1e6,
            readLatencyMS: latency(readLatency, prior.readLatency, readOps, prior.readOps),
            writeLatencyMS: latency(writeLatency, prior.writeLatency, writeOps, prior.writeOps)
        )
    }
}

public struct StorageTraffic: Encodable, Sendable {
    public let seconds: Double
    public let readMBps: Double
    public let writeMBps: Double
    public let readLatencyMS: Double?
    public let writeLatencyMS: Double?

    public var label: String {
        var lines = [String(format: "%.2f MB/s read · %.2f MB/s write", readMBps, writeMBps)]
        if let readLatencyMS { lines.append(String(format: "%.2f ms per read", readLatencyMS)) }
        if let writeLatencyMS { lines.append(String(format: "%.2f ms per write", writeLatencyMS)) }
        return lines.joined(separator: " · ")
    }
}

extension USBTopology {
    /// Update the known disks only. Reattachment changes the driver ID and starts a new interval.
    package func samplingTraffic(expectedInterval: TimeInterval = SamplingInterval.standard) -> Self {
        guard !driverRoutes.isEmpty else { return self }
        var copy = self
        copy.storageTraffic.removeAll()
        copy.baseline.removeAll()
        let time = ProcessInfo.processInfo.systemUptime
        let rows: [(UInt64, DiskCounters)]? = RegistryEntry.collect("IOBlockStorageDriver") { entry in
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry.handle, &id) == KERN_SUCCESS,
                  driverRoutes[id] != nil,
                  let stats = entry.property("Statistics") as? [String: Any],
                  let read = stats["Bytes (Read)"] as? UInt64, let written = stats["Bytes (Write)"] as? UInt64
            else { return nil }
            return (id, DiskCounters(time: time, read: read, written: written,
                                     readOps: stats["Operations (Read)"] as? UInt64,
                                     writeOps: stats["Operations (Write)"] as? UInt64,
                                     readLatency: stats["Latency Time (Read)"] as? UInt64,
                                     writeLatency: stats["Latency Time (Write)"] as? UInt64))
        }
        for (id, sample) in rows ?? [] {
            copy.baseline[id] = sample
            guard let prior = baseline[id], let route = driverRoutes[id],
                  let traffic = sample.change(from: prior, expectedInterval: expectedInterval) else { continue }
            copy.storageTraffic[route, default: []].append(traffic)
        }
        return copy
    }

    public var observationSummary: String {
        guard !storageTraffic.isEmpty else { return "Actual congestion unavailable without traffic samples." }
        return "Measured storage I/O covers visible block devices only. These readings cannot establish bus congestion."
    }
}
