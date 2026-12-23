// SPDX-License-Identifier: AGPL-3.0-only

import Testing
import Susuwatari
import ScopeCore
@testable import Calcifer

@Test func sensorMeasurementIsTypedAndPreservesStoppedFans() {
    #expect(SensorReading.classify("F0Ac") == .fan)
    #expect(SensorReading.classify("F0Tg") == nil)
    #expect(SensorReading.classify("F0Mn") == nil)
    #expect(SensorReading.classify("VD0R") == .voltage)
    #expect(SMCValue(type: 0x66706532, bytes: [0, 0]).measurement(.fan) == 0)
    #expect(SMCValue(type: 0x66706532, bytes: [0x1f, 0x40]).measurement(.fan) == 2000)
    #expect(SMCValue(type: 0x73703738, bytes: [0x1e, 0x80]).measurement(.temperature) == 30.5)
    #expect(SMCValue(type: 0x666c7420, bytes: [0, 0, 0x80, 0x7f]).measurement(.temperature) == nil)
    #expect(SMCValue(type: 0x73703738, bytes: [30, 0]).measurement(.power) == nil)
}

@Test func processSortKeepsUnavailableLastInEitherDirection() {
    func reading(_ pid: Int32, _ load: Double?) -> ProcessReading {
        .init(id: String(pid), pid: pid, name: "process-\(pid)", cpuPercent: load, memoryBytes: nil,
              gpuTimeMillisecondsPerSecond: nil, watts: nil, cpuEnergyJoules: nil)
    }
    let input = [reading(1, nil), reading(2, 0), reading(3, 135)]
    #expect(ProcessOrder.cpu.ordered(input, filter: "").map(\.pid) == [3, 2, 1])
    #expect(ProcessOrder.cpu.ordered(input, filter: "", ascending: true).map(\.pid) == [2, 3, 1])
    #expect(ProcessOrder.cpu.ordered(input, filter: "PROCESS", measuredOnly: true).map(\.pid) == [3, 2])
    #expect(ProcessOrder.pid.ordered(input, filter: "3").map(\.pid) == [3])
}

@Test func physicalFootprintIsConvertedNumerically() {
    let process = ProcessReading(id: "example", pid: 3, name: "sample", cpuPercent: nil,
                                 memoryBytes: 1_073_741_824, gpuTimeMillisecondsPerSecond: nil,
                                 watts: nil, cpuEnergyJoules: nil)
    #expect(Metric.Unit.bytes.formatted(ProcessOrder.memory.value(process)) == "1.0 GiB")
    #expect(Metric.Unit.throughput.formatted(1_000_000) == "1.0 MB/s")
    #expect(Metric.Unit.bytes.formatted(0) == "0 B")
    #expect(Metric.Unit.bytes.formatted(nil) == "—")
}
