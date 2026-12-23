// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Susuwatari

private func processObservation(pid: Int32 = 42, started: Int64 = 10, timestamp: UInt64,
                                user: UInt64 = 0, system: UInt64 = 0, energy: UInt64 = 0,
                                available: Bool = true) -> ProcessObservation {
    ProcessObservation(
        identity: ProcessIdentity(pid: pid, startSeconds: started, startMicroseconds: 1, name: "worker"),
        timestamp: timestamp,
        counters: available ? ProcessCounters(started: UInt64(started), userTicks: user, systemTicks: system,
                                              footprint: 0, energyNanojoules: energy) : nil
    )
}

private func processClient(id: UInt64 = 1, time: UInt64?, queueCount: Int = 1) -> ProcessGPUClient {
    ProcessGPUClient(registryID: id, pid: 42, queueCount: queueCount, nanoseconds: time)
}

@Test func processRatesUseMachTicksAndPreserveUnits() throws {
    var history = ProcessHistory()
    let first = history.update([processObservation(timestamp: 100, user: 50, energy: 1_000_000_000)],
                               gpu: [processClient(time: 100)], gpuTimestamp: 100, nanosecondsPerTick: 10)
    #expect(first[0].cpuPercent == nil)
    #expect(first[0].watts == nil)
    #expect(first[0].gpuTimeMillisecondsPerSecond == nil)
    #expect(first[0].memoryBytes == 0)
    #expect(first[0].cpuEnergyJoules == 1)
    let second = history.update([processObservation(timestamp: 200, user: 200, system: 50, energy: 1_000_002_000)],
                                gpu: [processClient(time: 2_100)], gpuTimestamp: 200, nanosecondsPerTick: 10)
    #expect(second[0].cpuPercent == 200)
    #expect(second[0].watts == 2)
    #expect(second[0].gpuTimeMillisecondsPerSecond == 2_000)
    #expect(try JSONSerialization.jsonObject(with: JSONEncoder().encode(second)) is [[String: Any]])
}

@Test func processZerosAreDistinctFromUnreadableCounters() {
    var history = ProcessHistory()
    _ = history.update([processObservation(timestamp: 100), processObservation(pid: 43, timestamp: 100, available: false)],
                       gpu: [processClient(time: 0)], gpuTimestamp: 100, nanosecondsPerTick: 1)
    let rows = history.update([processObservation(timestamp: 200), processObservation(pid: 43, timestamp: 200, available: false)],
                              gpu: [processClient(time: 0)], gpuTimestamp: 200, nanosecondsPerTick: 1)
    #expect(rows[0].cpuPercent == 0)
    #expect(rows[0].watts == 0)
    #expect(rows[0].gpuTimeMillisecondsPerSecond == 0)
    #expect(rows[1].cpuPercent == nil)
    #expect(rows[1].memoryBytes == nil)
    #expect(rows[1].watts == nil)
    #expect(rows[1].cpuEnergyJoules == nil)
    #expect(rows[1].gpuTimeMillisecondsPerSecond == nil)
}

@Test func processRestartAndCounterResetBreakRateBaselines() {
    var history = ProcessHistory()
    _ = history.update([processObservation(timestamp: 100, user: 100, energy: 100)],
                       gpu: [processClient(time: 100)], gpuTimestamp: 100, nanosecondsPerTick: 1)
    let reset = history.update([processObservation(timestamp: 200, user: 10, energy: 10)],
                               gpu: [processClient(time: 10)], gpuTimestamp: 200, nanosecondsPerTick: 1)
    #expect(reset[0].cpuPercent == nil)
    #expect(reset[0].watts == nil)
    #expect(reset[0].gpuTimeMillisecondsPerSecond == nil)
    let restarted = history.update([processObservation(started: 11, timestamp: 300, user: 500, energy: 500)],
                                   gpu: [processClient(time: 500)], gpuTimestamp: 300, nanosecondsPerTick: 1)
    #expect(restarted[0].id != reset[0].id)
    #expect(restarted[0].cpuPercent == nil)
    #expect(restarted[0].watts == nil)
    #expect(restarted[0].gpuTimeMillisecondsPerSecond == nil)
    let resumed = history.update([processObservation(started: 11, timestamp: 400, user: 600, energy: 600)],
                                 gpu: [processClient(time: 600)], gpuTimestamp: 400, nanosecondsPerTick: 1)
    #expect(resumed[0].cpuPercent == 100)
    #expect(resumed[0].watts == 1)
}

@Test func processGPUChurnAndMissingReadsCannotProduceZeroOrSpikes() {
    var history = ProcessHistory()
    _ = history.update([processObservation(timestamp: 100)], gpu: [processClient(time: 100)],
                       gpuTimestamp: 100, nanosecondsPerTick: 1)
    let added = history.update([processObservation(timestamp: 200)],
                               gpu: [processClient(time: 200), processClient(id: 2, time: 50_000)],
                               gpuTimestamp: 200, nanosecondsPerTick: 1)
    #expect(added[0].gpuTimeMillisecondsPerSecond == nil)
    let removed = history.update([processObservation(timestamp: 300)], gpu: [processClient(time: 300)],
                                 gpuTimestamp: 300, nanosecondsPerTick: 1)
    #expect(removed[0].gpuTimeMillisecondsPerSecond == nil)
    let queues = history.update([processObservation(timestamp: 400)], gpu: [processClient(time: 400, queueCount: 2)],
                                gpuTimestamp: 400, nanosecondsPerTick: 1)
    #expect(queues[0].gpuTimeMillisecondsPerSecond == nil)
    _ = history.update([processObservation(timestamp: 500)], gpu: nil, gpuTimestamp: 500, nanosecondsPerTick: 1)
    let recovery = history.update([processObservation(timestamp: 600)], gpu: [processClient(time: 600, queueCount: 2)],
                                  gpuTimestamp: 600, nanosecondsPerTick: 1)
    #expect(recovery[0].gpuTimeMillisecondsPerSecond == nil)
    #expect(recovery[0].cpuPercent == 0)
}

@Test func processMissingCPUReadAndZeroIntervalRequireFreshBaseline() {
    var history = ProcessHistory()
    _ = history.update([processObservation(timestamp: 100)], gpu: [], gpuTimestamp: 100, nanosecondsPerTick: 1)
    _ = history.update([processObservation(timestamp: 200, available: false)], gpu: [], gpuTimestamp: 200, nanosecondsPerTick: 1)
    let recovered = history.update([processObservation(timestamp: 300, user: 300)], gpu: [], gpuTimestamp: 300, nanosecondsPerTick: 1)
    #expect(recovered[0].cpuPercent == nil)
    #expect(recovered[0].watts == nil)
    let duplicate = history.update([processObservation(timestamp: 300, user: 300)], gpu: [], gpuTimestamp: 300, nanosecondsPerTick: 1)
    #expect(duplicate[0].cpuPercent == nil)
    #expect(duplicate[0].watts == nil)
}

@Test func processNamesAndGPUPropertiesAreStrictlyDecoded() {
    #expect(ProcessIdentity.sanitizedName("/Users/private/folder/worker\u{1B}\n") == "worker")
    #expect(ProcessIdentity.sanitizedName("helper\u{202E}") == "helper")
    #expect(ProcessGPUReader.creatorPID("pid 123, renderer") == 123)
    #expect(ProcessGPUReader.creatorPID("pid -1, renderer") == nil)
    #expect(ProcessGPUReader.creatorPID("pid １２３, renderer") == nil)
    #expect(ProcessGPUReader.creatorPID("pid 12 extra, renderer") == nil)
    #expect(ProcessGPUReader.accumulatedTime([["accumulatedGPUTime": 0]]) == 0)
    #expect(ProcessGPUReader.accumulatedTime([["accumulatedGPUTime": 4], ["accumulatedGPUTime": 6]]) == 10)
    #expect(ProcessGPUReader.accumulatedTime(nil) == nil)
    #expect(ProcessGPUReader.accumulatedTime([]) == nil)
    #expect(ProcessGPUReader.accumulatedTime([[:]]) == nil)
    #expect(ProcessGPUReader.accumulatedTime([["accumulatedGPUTime": -1]]) == nil)
    #expect(ProcessGPUReader.accumulatedTime([["accumulatedGPUTime": true]]) == nil)
    #expect(ProcessGPUReader.accumulatedTime([["accumulatedGPUTime": 1.5]]) == nil)
}
