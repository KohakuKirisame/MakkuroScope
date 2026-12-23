// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
@testable import Calcifer

@Test func siliconEnergyUsesUnitsAndRetainsIdleZero() {
    #expect(SiliconMath.watts(previous: 100, current: 2100, unit: "mJ", seconds: 2) == 1)
    #expect(SiliconMath.watts(previous: 100, current: 2_000_100, unit: "uJ", seconds: 2) == 1)
    #expect(SiliconMath.watts(previous: 100, current: 2_000_000_100, unit: "nJ", seconds: 2) == 1)
    #expect(SiliconMath.watts(previous: 100, current: 100, unit: "nJ", seconds: 2) == 0)
    #expect(SiliconMath.watts(previous: 100, current: 99, unit: "nJ", seconds: 2) == nil)
    #expect(SiliconMath.watts(previous: -1, current: 99, unit: "nJ", seconds: 2) == nil)
    #expect(SiliconMath.watts(previous: 0, current: 10, unit: "events", seconds: 2) == nil)
    #expect(SiliconMath.watts(previous: 0, current: 10, unit: "J", seconds: 0) == nil)
    #expect(SiliconMath.watts(previous: 0, current: 10, unit: "J", seconds: .infinity) == nil)
}

@Test func siliconFrequencyWeightsOnlyActiveTimeAndMatchesStateNames() throws {
    let before = [SiliconState(name: "DOWN", ticks: 10), SiliconState(name: "IDLE", ticks: 10), SiliconState(name: "V0P1", ticks: 10), SiliconState(name: "V1P0", ticks: 10)]
    let after = [SiliconState(name: "V1P0", ticks: 40), SiliconState(name: "IDLE", ticks: 40), SiliconState(name: "DOWN", ticks: 40), SiliconState(name: "V0P1", ticks: 20)]
    let frequencies = SiliconMath.frequencies(states: after, table: [1000, 3000], gpu: false)
    let value = try #require(SiliconMath.residency(previous: before, current: after, frequencies: frequencies))
    #expect(value.utilization == 40)
    #expect(value.frequency == 2500)
    let idle = [SiliconState(name: "DOWN", ticks: 110), SiliconState(name: "IDLE", ticks: 10), SiliconState(name: "V0P1", ticks: 10), SiliconState(name: "V1P0", ticks: 10)]
    let idleValue = try #require(SiliconMath.residency(previous: before, current: idle, frequencies: frequencies))
    #expect(idleValue.utilization == 0)
    #expect(idleValue.frequency == nil)
}

@Test func siliconUnmappedActiveStateDoesNotInventFrequency() throws {
    let before = [SiliconState(name: "OFF", ticks: 0), SiliconState(name: "P1", ticks: 0), SiliconState(name: "P2", ticks: 0)]
    let after = [SiliconState(name: "OFF", ticks: 50), SiliconState(name: "P1", ticks: 40), SiliconState(name: "P2", ticks: 10)]
    let frequencies = SiliconMath.frequencies(states: after, table: [0, 500], gpu: true)
    let value = try #require(SiliconMath.residency(previous: before, current: after, frequencies: frequencies))
    #expect(value.utilization == 50)
    #expect(value.frequency == nil)
    let reservedIdle = [SiliconState(name: "OFF", ticks: 50), SiliconState(name: "P1", ticks: 50), SiliconState(name: "P2", ticks: 0)]
    #expect(SiliconMath.residency(previous: before, current: reservedIdle, frequencies: frequencies)?.frequency == 500)
}

@Test func siliconResetMissingAndPartialCoreCollectionsAreUnavailable() {
    let before = [SiliconState(name: "OFF", ticks: 100), SiliconState(name: "P1", ticks: 100)]
    let reset = [SiliconState(name: "OFF", ticks: 10), SiliconState(name: "P1", ticks: 110)]
    #expect(SiliconMath.residency(previous: before, current: reset, frequencies: ["P1": 1000]) == nil)
    #expect(SiliconMath.residency(previous: before, current: [before[0]], frequencies: [:]) == nil)
    #expect(SiliconMath.residency(previous: before, current: before, frequencies: [:]) == nil)
    #expect(SiliconMath.aggregate([SiliconResidency(active: 10, total: 100, weightedMHz: 10000), nil]) == nil)
    let sum = SiliconMath.aggregate([SiliconResidency(active: 10, total: 100, weightedMHz: 10000), SiliconResidency(active: 90, total: 100, weightedMHz: 270000)])
    #expect(sum?.utilization == 50)
    #expect(sum?.frequency == 2800)
}

@Test func siliconANEOnlyAcceptsNativeTimeResidenciesAndExplicitFrequencyUnits() {
    #expect(SiliconSampler.isANEStates(group: "ANE Stats", subgroup: "ANE Performance States", name: "ANE0", unit: "24Mticks"))
    #expect(!SiliconSampler.isANEStates(group: "PMP0", subgroup: "SOC Floor", name: "ANE", unit: "events"))
    #expect(!SiliconSampler.isANEStates(group: "ANE Stats", subgroup: "Bandwidth", name: "ANE", unit: "B"))
    let values = SiliconSampler.namedFrequencies([SiliconState(name: "1.2 GHz", ticks: 0), SiliconState(name: "700 MHz", ticks: 0), SiliconState(name: "P3", ticks: 0)])
    #expect(values["1.2 GHz"] == 1200)
    #expect(values["700 MHz"] == 700)
    #expect(values["P3"] == nil)
}

@Test func siliconCLPCRequiresKnownDriverAndOSLayout() {
    let ids = SiliconCLPC.identifiers(bundle: "com.apple.driver.AppleT6050CLPC", major: 27)
    #expect(ids["cpu"] == 0x00000010d3ab60bb)
    #expect(ids["gpu"] == 0x0000001927cd4ce5)
    #expect(ids["ane"] == 0x000000188c0f1c59)
    #expect(SiliconCLPC.identifiers(bundle: "com.apple.driver.AppleT6050CLPC", major: 28).isEmpty)
    #expect(SiliconCLPC.identifiers(bundle: "com.apple.driver.AppleUnknownCLPC", major: 27).isEmpty)
    #expect(SiliconRegistry.table(Data([0, 1, 2]), scale: 1e6) == nil)
    #expect(SiliconRegistry.table(Data([0x40, 0x42, 0x0f, 0, 0, 0, 0, 0]), scale: 1e6) == [1])
}
