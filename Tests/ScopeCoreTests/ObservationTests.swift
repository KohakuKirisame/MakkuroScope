// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import Calcifer
import GriefSeed
import Homura
@testable import Susuwatari

@Test func weightedEnergyExcludesGaps() throws {
    let start = Date()
    var trend = Trend()
    for (time, value): (Double, Double?) in [(0, 0), (2, 20), (3, 10), (4, nil), (5, 80), (60, 12)] {
        trend.append(value, at: start.addingTimeInterval(time))
    }
    #expect(trend.seconds == 3)
    #expect(trend.peak == 80)
    #expect(trend.minimum == 0)
    #expect(abs(try #require(trend.wattHours) * 3600 - 35) < 0.0001)
    #expect(trend.points.last?.segment == 2)
}

@Test func archiveNeedsManualAssignmentWithoutStrongIdentity() throws {
    func port(_ active: Bool, _ faults: UInt64) -> Susuwatari.Port {
        .init(kind: .usbC, number: 1, connected: active, activeTransports: nil,
              connectionCount: 6, overcurrentCount: faults)
    }
    let time = Date()
    var book = CableHistory()
    book.observe([port(true, 5)], at: time)
    book.create(portID: "USB-C 1", name: "Travel")
    book.observe([port(true, 6)], at: time.addingTimeInterval(2))
    book.observe([port(false, 6)], at: time.addingTimeInterval(3))
    book.observe([port(true, 6)], at: time.addingTimeInterval(4))
    #expect(book.assigned(to: "USB-C 1") == nil)
    #expect(book.stability(portID: "USB-C 1").score == 0)
    let id = try #require(book.profiles.first?.id)
    book.attach(id, to: "USB-C 1")
    book.observe([port(true, 6)], at: time.addingTimeInterval(5))
    let profiles = try JSONDecoder().decode([CableProfile].self, from: JSONEncoder().encode(book.profiles))
    #expect(profiles.first?.stability.score == 50)
    #expect(profiles.first?.records.first?.failures == 1)
}

@Test func displayJoinRejectsAmbiguousIdentity() throws {
    let a = try #require(PanelKey(vendor: 1, model: 4, serial: nil))
    #expect(a.uniqueMatch(in: [a], among: [a, a]) == nil)
    #expect(a.uniqueMatch(in: [a, a], among: [a]) == nil)
    #expect(a.uniqueMatch(in: [a], among: [a]) == 0)
}

@Test func cableDropRequiresPairedMeterReadings() throws {
    var drop = CableDrop()
    let invalid = drop.add(source: 5, sink: 6, amps: 1)
    let zero = drop.add(source: 5, sink: 4.9, amps: 0)
    #expect(!invalid && !zero)
    let first = drop.add(source: 5, sink: 4.9, amps: 1)
    #expect(first && drop.medianMilliohms == nil)
    let second = drop.add(source: 5, sink: 4.8, amps: 2)
    let third = drop.add(source: 5, sink: 4.7, amps: 2)
    #expect(second && third)
    #expect(abs(try #require(drop.medianMilliohms) - 100) < 0.001)
}
