// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
@testable import Calcifer

@Test func powerZeroAndMissingAreDistinct() {
    let battery = EnergyReader.battery(["CycleCount": 0, "ChargerData": ["ChargingCurrent": 0]], temperatureCelsius: 0)
    #expect(battery.cycleCount == 0)
    #expect(battery.temperatureCelsius == 0)
    #expect(battery.chargeCurrentLimitAmps == 0)
    #expect(battery.fullChargeCapacityMAh == nil)
    #expect(battery.notChargingReason == nil)
}

@Test func powerContractNeedsExplicitFixedClass() {
    let values: [String: Any] = ["Voltage (mV)": 20000, "Max Current (mA)": 3000, "Max Power (mW)": 60000]
    let unknown = EnergyReader.option(values)
    #expect(unknown?.volts == 20)
    #expect(unknown?.watts == 60)
    #expect(unknown?.fixedVoltage == nil)
    var fixed = values
    fixed["Class"] = "IOPortFeaturePowerSourceOptionFixed"
    #expect(EnergyReader.option(fixed)?.fixedVoltage == true)
    fixed["Class"] = NSNull()
    #expect(EnergyReader.option(fixed)?.fixedVoltage == false)
}

@Test func powerDecodersRejectMalformedAndNonfinite() {
    #expect(SMCValue(type: 0x666c7420, bytes: [0, 0, 0, 0]).float == 0)
    #expect(SMCValue(type: 0x666c7420, bytes: [0, 0, 128, 127]).float == nil)
    #expect(SMCValue(type: 0x75693136, bytes: [0x4e, 0x20]).unsigned == 20000)
    #expect(SMCValue(type: 0, bytes: Array(repeating: 0, count: 16)).identity == nil)
    #expect(EnergyReader.normalizedIdentity("invalid") == nil)
    #expect(EnergyReader.normalizedIdentity("00000000-0000-0000-0000-000000000000") == nil)
    #expect(EnergyReader.signedCurrent(NSNumber(value: UInt64.max - 999)) == -1000)
}

@Test func powerCapacityAndHealthHold() {
    let battery = EnergyReader.battery(["BatteryData": ["DesignCapacity": 5000, "FullChargeCapacity": 4500], "ChargerData": ["NotChargingReason": UInt64(1) << 55]], temperatureCelsius: 30.5)
    #expect(battery.healthPercent == 90)
    #expect(battery.temperatureCelsius == 30.5)
    #expect(battery.limitationDescription?.contains("Battery health hold") == true)
}

@Test func powerIdentityJoinRejectsEveryAmbiguity() {
    let identity = "11111111111111111111111111111111"
    let meter = EnergySMCChannel(identity: identity, voltage: 5, current: 0, present: false, contract: nil)
    #expect(EnergyReader.uniqueMeter(identity: identity, portIdentities: [identity], meters: [meter])?.current == 0)
    #expect(EnergyReader.uniqueMeter(identity: identity, portIdentities: [identity, identity], meters: [meter]) == nil)
    #expect(EnergyReader.uniqueMeter(identity: identity, portIdentities: [identity], meters: [meter, meter]) == nil)
    #expect(EnergyReader.uniqueMeter(identity: nil, portIdentities: [nil], meters: [meter]) == nil)
}
