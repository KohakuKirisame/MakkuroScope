// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// System-reported memory/capacity and measured counter deltas. All rates are bytes/second.
/// No paths, interface names, or device identifiers are included in this report.
public struct SystemReport: Encodable, Sendable {
    /// Anonymous resident memory excluding purgeable pages, plus wired and compressed memory.
    public let memoryUsedBytes: UInt64?
    /// The kernel's pressure category: normal, warning, or critical.
    public let memoryPressure: String?
    /// Physical memory occupied by the compressor, not the uncompressed size of its contents.
    public let compressedBytes: UInt64?
    public let swapUsedBytes: UInt64?
    public let swapTotalBytes: UInt64?
    /// Capacity of the startup filesystem; APFS volumes sharing its container are not summed.
    public let diskTotalBytes: UInt64?
    /// Startup filesystem space available to an ordinary user, excluding purgeable space.
    public let diskFreeBytes: UInt64?
    /// Aggregate physical block-device traffic, excluding disk images and layered duplicates.
    public let diskReadBps: Double?
    public let diskWriteBps: Double?
    /// Aggregate Ethernet/Wi-Fi enN interface traffic, excluding loopback, tunnels and bridges.
    public let receivedBps: Double?
    public let sentBps: Double?
}

/// The owner serializes calls. Sampling performs no waits and retains only counter baselines.
public final class SystemSampler {
    private var diskBaseline = SystemRateBaseline<UInt64>()
    private var networkBaseline = SystemRateBaseline<SystemNetworkKey>()

    public init() {}

    public func reset() {
        diskBaseline.reset()
        networkBaseline.reset()
    }

    public func sample() -> SystemReport {
        let memory = SystemMemoryReader.read()
        let swap = SystemMemoryReader.swap()
        let capacity = SystemIOReader.capacity()
        let diskCounters = SystemIOReader.disks()
        let diskRates = diskBaseline.update(diskCounters, at: ProcessInfo.processInfo.systemUptime)
        let networkCounters = SystemIOReader.network()
        let networkRates = networkBaseline.update(networkCounters, at: ProcessInfo.processInfo.systemUptime)
        return SystemReport(
            memoryUsedBytes: memory.used, memoryPressure: SystemMemoryReader.pressure(),
            compressedBytes: memory.compressed, swapUsedBytes: swap?.used, swapTotalBytes: swap?.total,
            diskTotalBytes: capacity?.total, diskFreeBytes: capacity?.free,
            diskReadBps: diskRates?.first, diskWriteBps: diskRates?.second,
            receivedBps: networkRates?.first, sentBps: networkRates?.second
        )
    }
}
