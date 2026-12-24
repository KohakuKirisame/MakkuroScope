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

    /// Require continuity across both inventories. A reader can keep the same
    /// block driver when the card changes, and an enN unit can be reassigned.
    package func matchingTraffic(_ ports: [Port], previous: [Port]) -> [Port] {
        ports.map { current in
            guard current.kind == .sdxc || current.kind == .ethernet,
                  current.connected == true,
                  let prior = previous.first(where: { $0.id == current.id }), prior.connected == true,
                  prior.sessionKey == current.sessionKey, prior.connectionCount == current.connectionCount else { return current }
            var port = current
            if let id = port.sdCard?.storageDriverID, prior.sdCard?.storageDriverID == id,
               port.sessionKey != nil, let rate = diskBaseline.deviceRates[id] {
                port.traffic = .storage(readBytesPerSecond: rate.first, writtenBytesPerSecond: rate.second)
            }
            if let name = port.ethernet?.interfaceName, prior.ethernet?.interfaceName == name {
                let matches = networkBaseline.deviceRates.filter { $0.key.name == name }
                if matches.count == 1, let rate = matches.first?.value {
                    port.traffic = .network(receivedBytesPerSecond: rate.first, sentBytesPerSecond: rate.second)
                }
            }
            return port
        }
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
