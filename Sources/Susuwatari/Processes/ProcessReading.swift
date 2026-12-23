// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Kernel-reported process counters. Rates require two uninterrupted observations.
public struct ProcessReading: Encodable, Sendable, Identifiable {
    public let id: String
    public let pid: Int32
    /// Kernel command name; macOS limits this name to 16 bytes.
    public let name: String
    /// One fully occupied logical CPU is 100%; multithreaded processes may exceed 100%.
    public let cpuPercent: Double?
    /// Physical memory footprint from proc_pid_rusage, in bytes.
    public let memoryBytes: UInt64?
    /// Sum of GPU queue execution time, in milliseconds per wall-clock second.
    /// Concurrent queues can exceed 1,000 ms/s. This is not GPU utilization.
    public let gpuTimeMillisecondsPerSecond: Double?
    /// Average CPU power from the kernel's ri_energy_nj counter, in watts.
    /// GPU power and other device power are not included.
    public let watts: Double?
    /// Lifetime CPU energy reported by ri_energy_nj, in joules.
    public let cpuEnergyJoules: Double?

    public init(id: String, pid: Int32, name: String, cpuPercent: Double?, memoryBytes: UInt64?,
                gpuTimeMillisecondsPerSecond: Double?, watts: Double?, cpuEnergyJoules: Double?) {
        self.id = id
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
        self.gpuTimeMillisecondsPerSecond = gpuTimeMillisecondsPerSecond
        self.watts = watts
        self.cpuEnergyJoules = cpuEnergyJoules
    }
}

struct ProcessIdentity: Equatable {
    let pid: Int32
    let startSeconds: Int64
    let startMicroseconds: Int32
    let name: String

    var id: String { "pid:\(pid):\(startSeconds):\(startMicroseconds)" }

    static func sanitizedName(_ name: String) -> String {
        let basename = name.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        return String(basename.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.illegalCharacters.contains($0)
        }).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ProcessCounters {
    let started: UInt64
    let userTicks: UInt64
    let systemTicks: UInt64
    let footprint: UInt64
    let energyNanojoules: UInt64
}

struct ProcessObservation {
    let identity: ProcessIdentity
    let timestamp: UInt64
    let counters: ProcessCounters?
}

struct ProcessGPUClient {
    let registryID: UInt64
    let pid: Int32
    /// A change in the queue list invalidates the interval even if the total increased.
    let queueCount: Int
    let nanoseconds: UInt64?
}

/// Keeps only the preceding observation; missing samples and PID reuse break the baseline.
struct ProcessHistory {
    var processes: [Int32: ProcessObservation] = [:]
    var gpuClients: [UInt64: ProcessGPUClient] = [:]
    var gpuTimestamp: UInt64?

    mutating func update(_ observations: [ProcessObservation], gpu: [ProcessGPUClient]?,
                         gpuTimestamp: UInt64, nanosecondsPerTick: Double) -> [ProcessReading] {
        let currentGPU = Dictionary((gpu ?? []).map { ($0.registryID, $0) }, uniquingKeysWith: { first, _ in first })
        let currentGroups = Dictionary(grouping: currentGPU.values, by: \.pid)
        let previousGroups = Dictionary(grouping: gpuClients.values, by: \.pid)
        let gpuElapsed = self.gpuTimestamp.flatMap { Self.elapsed(from: $0, to: gpuTimestamp) }
        var readings: [ProcessReading] = []
        readings.reserveCapacity(observations.count)
        for observation in observations {
            let identity = observation.identity
            let previous = processes[identity.pid].flatMap { $0.identity == identity ? $0 : nil }
            let elapsed = previous.flatMap { Self.elapsed(from: $0.timestamp, to: observation.timestamp) }
            var cpu: Double?
            var power: Double?
            var sameLifetime = previous != nil
            if let current = observation.counters, let old = previous?.counters {
                sameLifetime = current.started == old.started
                if sameLifetime, let elapsed {
                    if let user = Self.delta(old.userTicks, current.userTicks),
                       let system = Self.delta(old.systemTicks, current.systemTicks) {
                        cpu = (Double(user) + Double(system)) / elapsed * 100
                    }
                    if let energy = Self.delta(old.energyNanojoules, current.energyNanojoules),
                       nanosecondsPerTick > 0 {
                        power = Double(energy) / (elapsed * nanosecondsPerTick)
                    }
                }
            }
            var gpuRate: Double?
            if sameLifetime, gpu != nil, let gpuElapsed, nanosecondsPerTick > 0,
               let clients = currentGroups[identity.pid], let oldClients = previousGroups[identity.pid],
               Set(clients.map(\.registryID)) == Set(oldClients.map(\.registryID)) {
                var total: Double? = 0
                for client in clients {
                    guard let old = gpuClients[client.registryID], old.pid == client.pid,
                          old.queueCount == client.queueCount,
                          let previousTime = old.nanoseconds, let currentTime = client.nanoseconds,
                          let increment = Self.delta(previousTime, currentTime) else {
                        total = nil
                        break
                    }
                    total = total.map { $0 + Double(increment) }
                }
                // ns / ns gives seconds of GPU execution per wall second; multiply by 1,000.
                gpuRate = total.map { $0 / (gpuElapsed * nanosecondsPerTick) * 1_000 }
            }
            readings.append(ProcessReading(
                id: identity.id, pid: identity.pid, name: identity.name,
                cpuPercent: cpu, memoryBytes: observation.counters?.footprint,
                gpuTimeMillisecondsPerSecond: gpuRate, watts: power,
                cpuEnergyJoules: observation.counters.map { Double($0.energyNanojoules) / 1_000_000_000 }
            ))
        }
        processes = Dictionary(observations.map { ($0.identity.pid, $0) }, uniquingKeysWith: { first, _ in first })
        gpuClients = currentGPU
        self.gpuTimestamp = gpu == nil ? nil : gpuTimestamp
        return readings.sorted { $0.pid < $1.pid }
    }

    private static func elapsed(from previous: UInt64, to current: UInt64) -> Double? {
        current > previous ? Double(current - previous) : nil
    }

    private static func delta(_ previous: UInt64, _ current: UInt64) -> UInt64? {
        current >= previous ? current - previous : nil
    }
}
