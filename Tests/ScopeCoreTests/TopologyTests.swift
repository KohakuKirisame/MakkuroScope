// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
@testable import Dango

struct TopologyTests {
    @Test func deviceTreeBusIndexIsLittleEndian() {
        #expect(USBTopology.busIndex(Data([2, 0, 0, 0])) == 2)
        #expect(USBTopology.busIndex(Data([2, 0])) == nil)
        #expect(USBTopology.busIndex(NSNumber(value: 3)) == 3)
    }

    @Test func descriptorPowerUnitsAndMalformedChain() {
        let config: [UInt8] = [9, 2, 9, 0, 0, 1, 0, 0x80, 50]
        #expect(USBTopology.configurationFields(config, speedMbps: 480)["Configuration requested maximum"]?.contains("100 mA") == true)
        #expect(USBTopology.configurationFields(config, speedMbps: 5000)["Configuration requested maximum"]?.contains("400 mA") == true)
        #expect(USBTopology.configurationFields(config, speedMbps: nil)["Configuration bMaxPower"] != nil)
        #expect(USBTopology.configurationFields([9, 2, 30, 0, 0, 1, 0, 0x80, 50], speedMbps: 480)["IOUSBHost configuration"] == "Truncated descriptor")
    }
    @Test func speedCodesPreserveLowSpeedAndUnknown() {
        #expect(USBTopology.speedMbps(code: 0) == 1.5)
        #expect(USBTopology.speedMbps(code: 5) == 20_000)
        #expect(USBTopology.speedMbps(code: 6) == nil)
    }
    @Test func allocationIsNotActualCongestion() {
        let children = (1...2).map { USBTopologyNode(id: "hub/d\($0)", name: "Device", kind: .device, speedMbps: 480, allocatedMilliamps: 300) }
        let topology = USBTopology(nodes: [.init(id: "hub", name: "Hub", kind: .hub, speedMbps: 480, budgetMilliamps: 500, children: children)])
        #expect(Set(topology.findings.map(\.code)) == ["shared", "power"])
        #expect(topology.findings.allSatisfy { $0.evidence.contains("Theoretical") })
        #expect(topology.textReport.contains("congestion unavailable"))
    }
    @Test func missingAllocationDoesNotBecomeZero() {
        let topology = USBTopology(nodes: [.init(id: "p", name: "Port", kind: .port, budgetMilliamps: 0, children: [.init(id: "d", name: "Device", kind: .device)])])
        #expect(!topology.findings.contains { $0.code == "power" })
        #expect(topology.nodes.first?.budgetMilliamps == 0)
        #expect(topology.nodes.first?.children.first?.allocatedMilliamps == nil)
    }
    @Test func exportIncludesNestedNodesAndEscapesXML() throws {
        let topology = USBTopology(nodes: [.init(id: "root", name: "Root", kind: .controller, children: [.init(id: "root/p", name: "Port & <one>", kind: .port)])])
        #expect(topology.flattenedNodes.count == 2)
        #expect(topology.idlePortCount == 1)
        #expect(topology.svgDocument.contains("Port &amp; &lt;one&gt;"))
        #expect(topology.svgDocument.contains("root/p"))
        let text = String(decoding: try topology.jsonData(), as: UTF8.self)
        #expect(!text.contains("serialNumber"))
        #expect(!text.contains("UUID"))
    }
}

@Test func storageTrafficUsesAnObservedInterval() throws {
    let a = DiskCounters(time: 1, read: 10, written: 0, readOps: 0, writeOps: 0, readLatency: 0, writeLatency: 0)
    let b = DiskCounters(time: 3, read: 2_000_010, written: 0, readOps: 2, writeOps: 0, readLatency: 5_000_000, writeLatency: 0)
    let io = try #require(b.change(from: a))
    #expect(io.readMBps == 1 && io.writeMBps == 0)
    #expect(io.readLatencyMS == 2.5 && io.writeLatencyMS == nil)
    #expect(a.change(from: b) == nil)
    let slow = DiskCounters(time: 11.5, read: 10_500_010, written: 0, readOps: 0, writeOps: 0, readLatency: 0, writeLatency: 0)
    #expect(slow.change(from: a) == nil)
    #expect(slow.change(from: a, expectedInterval: 10)?.readMBps == 1)
    #expect(slow.change(from: b, expectedInterval: 0.5) == nil)
}
