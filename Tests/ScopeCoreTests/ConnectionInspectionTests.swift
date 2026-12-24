// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Susuwatari
@testable import Dango
import Homura
import ScopeCore

@Test func cableAssignmentsStayWithinConnectorFamilies() throws {
    func port(_ kind: Susuwatari.Port.Kind) -> Susuwatari.Port {
        .init(kind: kind, number: 1, connected: true, activeTransports: nil,
              connectionCount: nil, overcurrentCount: nil)
    }
    let hdmi = port(.hdmi), sd = port(.sdxc), network = port(.ethernet)
    var history = CableHistory()
    history.observe([hdmi, sd, network], at: .now)
    #expect(history.current[sd.id] == nil)
    #expect(sd.trafficMetrics.map(\.id) == ["sdxc.1.read", "sdxc.1.write"])
    #expect(network.trafficMetrics.map(\.id) == ["ethernet.1.in", "ethernet.1.out"])
    history.create(portID: hdmi.id, name: "Display")
    history.setResistance(42, for: hdmi.id)
    #expect(history.current[hdmi.id]?.resistanceMilliohms == nil)
    history.stopObserving()
    history.observe([hdmi, network], at: .now)
    let id = try #require(history.availableProfiles(for: hdmi.id).first?.id)
    history.attach(id, to: network.id)
    #expect(history.assigned(to: network.id) == nil)
}

@Test func usbEthernetUplinkFollowsTheExactRegisteredDevice() throws {
    let device = USBDevice(vendorID: nil, productID: nil, deviceClass: nil)
    let adapter = USBTopologyNode(id: "hub/adapter", name: "Adapter", kind: .adapter,
                                  physicalPort: 3, device: device, speedMbps: 10_000)
    let hub = USBTopologyNode(id: "hub", name: "Hub", kind: .hub, device: device, speedMbps: 5_000, children: [adapter])
    var tree = USBTopology(nodes: [hub])
    tree.deviceRoutes[879124] = adapter.id
    let path = try #require(tree.uplink(for: 879124, ethernetGbps: 10))
    #expect(path.adapterMbps == 10_000 && path.lowestReportedMbps == 5_000)
    #expect(path.connector == "USB-C 3" && path.slowerThanEthernet == true)
    #expect(tree.uplink(for: 879125, ethernetGbps: 10) == nil)
    let data = try tree.jsonData()
    #expect(!String(decoding: data, as: UTF8.self).contains("879124"))
}

@Test func portTrafficPreservesSeparateCountersDuringUnrelatedHotplug() {
    var sampler = SystemRateBaseline<Int>()
    _ = sampler.update([1: .init(first: 110, second: 20)], at: 1)
    let aggregate = sampler.update([1: .init(first: 120, second: 20), 2: .init(first: 90, second: 80)], at: 3)
    #expect(aggregate == nil && sampler.deviceRates[2] == nil)
    #expect(sampler.deviceRates[1]?.first == 5 && sampler.deviceRates[1]?.second == 0)
    _ = sampler.update([1: .init(first: 1, second: 25)], at: 4)
    #expect(sampler.deviceRates[1]?.first == nil && sampler.deviceRates[1]?.second == 5)
    sampler.reset()
    #expect(sampler.deviceRates.isEmpty)
}

@Test func displayClockIncludesBlankingAndRequiresProgressiveTiming() throws {
    var timing: [String: Any] = ["IsInterlaced": false,
        "HorizontalAttributes": ["Total": 2200, "Active": 1920],
        "VerticalAttributes": ["Total": 1125, "Active": 1080, "PreciseSyncRate": 60 * 65_536]]
    let signal = try #require(DisplayTiming(timing))
    #expect(signal.pixelClockMHz == 148.5 && signal.refreshHz == 60)
    timing["IsInterlaced"] = true
    #expect(DisplayTiming(timing) == nil)
}
