// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Susuwatari

@Test func systemRatesRequireComparableCounters() {
    var baseline = SystemRateBaseline<Int>()
    #expect(baseline.update([1: .init(first: 100, second: 200)], at: 1) == nil)
    let zero = baseline.update([1: .init(first: 100, second: 200)], at: 2)
    #expect(zero?.first == 0)
    #expect(zero?.second == 0)
    let rate = baseline.update([1: .init(first: 300, second: 300)], at: 4)
    #expect(rate?.first == 100)
    #expect(rate?.second == 50)
    #expect(baseline.update(nil, at: 5) == nil)
    #expect(baseline.update([1: .init(first: 500, second: 400)], at: 6) == nil)
    baseline.reset()
    #expect(baseline.update([1: .init(first: 600, second: 500)], at: 7) == nil)
}

@Test func systemRatesRejectReplacementAndIndividualRollback() {
    var baseline = SystemRateBaseline<Int>()
    _ = baseline.update([1: .init(first: 100, second: 100), 2: .init(first: 10, second: 10)], at: 1)
    // The total grew, but device 1 restarted. Do not mask the rollback by summing first.
    let rollback = baseline.update([1: .init(first: 1, second: 200), 2: .init(first: 1_000, second: 20)], at: 2)
    #expect(rollback?.first == nil)
    #expect(rollback?.second == 110)
    #expect(baseline.update([1: .init(first: 2, second: 210)], at: 3) == nil)
    #expect(baseline.update([3: .init(first: 2, second: 210)], at: 4) == nil)
    #expect(baseline.update([3: .init(first: 3, second: 220)], at: 4) == nil)
}

@Test func systemMemoryKeepsZerosAndRejectsImpossibleReadings() {
    let memory = SystemMemoryReader.memoryBytes(anonymousPages: 80, purgeablePages: 10, wiredPages: 20, compressorPages: 5, pageSize: 16_384)
    #expect(memory.used == 95 * 16_384)
    #expect(memory.compressed == 5 * 16_384)
    let zero = SystemMemoryReader.memoryBytes(anonymousPages: 0, purgeablePages: 0, wiredPages: 0, compressorPages: 0, pageSize: 16_384)
    #expect(zero.used == 0)
    #expect(zero.compressed == 0)
    #expect(SystemMemoryReader.memoryBytes(anonymousPages: 0, purgeablePages: 1, wiredPages: 0, compressorPages: 0, pageSize: 16_384).used == nil)
    #expect(SystemMemoryReader.bytes(pages: UInt64.max, pageSize: 16_384) == nil)
    #expect(SystemMemoryReader.pressureCategory(1) == "normal")
    #expect(SystemMemoryReader.pressureCategory(2) == "warning")
    #expect(SystemMemoryReader.pressureCategory(4) == "critical")
    #expect(SystemMemoryReader.pressureCategory(0) == nil)
}

@Test func systemNetworkExcludesTrafficAlreadyCountedOnPhysicalLinks() {
    #expect(SystemIOReader.isIncludedNetwork(name: "en0", type: 6))
    #expect(SystemIOReader.isIncludedNetwork(name: "en12", type: 6))
    for name in ["lo0", "utun0", "bridge0", "vmenet0", "awdl0", "llw0", "en", "en0x"] {
        #expect(!SystemIOReader.isIncludedNetwork(name: name, type: 6))
    }
    #expect(!SystemIOReader.isIncludedNetwork(name: "en0", type: 24))
}

@Test func systemDiskCountersRejectBooleanAndNegativeValues() {
    #expect(SystemIOReader.unsignedCounter(NSNumber(value: 0)) == 0)
    #expect(SystemIOReader.unsignedCounter(NSNumber(value: UInt64.max)) == UInt64.max)
    #expect(SystemIOReader.unsignedCounter(NSNumber(value: -1)) == nil)
    #expect(SystemIOReader.unsignedCounter(NSNumber(value: true)) == nil)
    #expect(SystemIOReader.unsignedCounter("120") == nil)
}

@Test func customSamplingAcceptsDecimalSeparatorsAndKeepsAValidCadence() {
    let fr = Locale(identifier: "fr")
    let en = Locale(identifier: "en")
    #expect(SamplingInterval.standard == 2)
    #expect(SamplingInterval.parse(" 0,5 ", locale: fr) == 0.5)
    #expect(SamplingInterval.parse("2.7", locale: en) == 2.7)
    #expect(SamplingInterval.parse("12,36", locale: fr) == 12.4)
    #expect(SamplingInterval.parse("60", locale: en) == 60)
    for invalid in ["", "0", "0.49", "-1", "3s", "1,000", "60.1", "NaN", "inf"] {
        #expect(SamplingInterval.parse(invalid, locale: en) == nil)
    }
    #expect(SamplingInterval.validated(.infinity) == nil)
    #expect(SamplingInterval.maximumGap(for: 60) == 90)
    #expect(SamplingInterval.maximumGap(for: 2, minimum: 3) == 3)
}
