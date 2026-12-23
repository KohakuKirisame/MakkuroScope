// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation

/// Serial-use sampler. No waits, subprocesses, writes, command arguments, or environment reads.
public final class ProcessSampler {
    private var history = ProcessHistory()
    private let nanosecondsPerTick: Double

    public init() {
        var timebase = mach_timebase_info_data_t()
        let status = mach_timebase_info(&timebase)
        nanosecondsPerTick = status == KERN_SUCCESS && timebase.denom > 0
            ? Double(timebase.numer) / Double(timebase.denom) : 0
    }

    public func reset() { history = ProcessHistory() }

    public func sample() -> [ProcessReading]? {
        guard let identities = Self.identities() else {
            reset()
            return nil
        }
        var observations: [ProcessObservation] = []
        observations.reserveCapacity(identities.count)
        for identity in identities {
            let counters = Self.counters(pid: identity.pid)
            observations.append(ProcessObservation(identity: identity, timestamp: mach_continuous_time(), counters: counters))
        }
        let gpu = ProcessGPUReader.collect()
        let gpuTimestamp = mach_continuous_time()
        // Exclude processes that exited, restarted, or exec'd during collection.
        guard let confirmed = Self.identities() else {
            reset()
            return nil
        }
        let current = Dictionary(confirmed.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        observations.removeAll { current[$0.identity.pid] != $0.identity }
        return history.update(observations, gpu: gpu, gpuTimestamp: gpuTimestamp, nanosecondsPerTick: nanosecondsPerTick)
    }

    private static func identities() -> [ProcessIdentity]? {
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var requested = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &requested, nil, 0) == 0 else { return nil }
        let stride = MemoryLayout<kinfo_proc>.stride
        // Processes can start between size and data reads; retry the same source on ENOMEM.
        for _ in 0..<3 {
            let capacity = requested / stride + 128
            guard capacity > 0, capacity <= 1_000_000 else { return nil }
            var processes = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
            var size = capacity * stride
            let status = processes.withUnsafeMutableBytes {
                sysctl(&mib, UInt32(mib.count), $0.baseAddress, &size, nil, 0)
            }
            if status == 0 {
                guard size <= capacity * stride, size % stride == 0 else { return nil }
                return processes.prefix(size / stride).compactMap { process in
                    let pid = process.kp_proc.p_pid
                    guard pid >= 0 else { return nil }
                    let start = process.kp_proc.p_un.__p_starttime
                    let name = withUnsafeBytes(of: process.kp_proc.p_comm) {
                        String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
                    }
                    return ProcessIdentity(pid: pid, startSeconds: Int64(start.tv_sec),
                                           startMicroseconds: Int32(start.tv_usec),
                                           name: ProcessIdentity.sanitizedName(name))
                }
            }
            guard errno == ENOMEM else { return nil }
            requested = max(size, capacity * stride)
        }
        return nil
    }

    private static func counters(pid: Int32) -> ProcessCounters? {
        var usage = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        guard status == 0 else { return nil }
        return ProcessCounters(started: usage.ri_proc_start_abstime,
                               userTicks: usage.ri_user_time, systemTicks: usage.ri_system_time,
                               footprint: usage.ri_phys_footprint, energyNanojoules: usage.ri_energy_nj)
    }
}
