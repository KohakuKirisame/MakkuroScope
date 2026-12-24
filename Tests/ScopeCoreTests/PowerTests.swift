// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
@testable import Calcifer
@testable import GriefSeed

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

@Test func aSinkContractNeverAppliesToTheDormantOutputMeter() {
    let input = PowerChannel(id: "system-input", title: "Input", direction: "In", source: "SMC",
                             volts: 20, amps: 1, watts: 20)
    let output = PowerChannel(id: "port-USB-C 1-output", title: "Output", direction: "Out", source: "SMC",
                              volts: 0, amps: 0, watts: 0)
    let contract = PowerContract(volts: 20, amps: 3, watts: 60, source: "PD", fixedVoltage: true)
    let port = PortPower(portID: "USB-C 1", role: "Sink", connected: true, advertisedOptions: [contract],
                         selectedContract: contract, controllerContract: nil, output: output)
    let power = Power(source: .ac, batteryPercent: nil, isCharging: true, adapterWatts: 60,
                      charger: nil, battery: nil, channels: [input, output], portPower: [port], soleInputPortID: port.portID)
    let readings = DiagnosticObservation.powerReadings(power)
    #expect(readings.first?.fixedContractVolts == 20)
    #expect(readings.last?.fixedContractVolts == nil)
    #expect(readings.last?.volts == 0)
}

@Test func desktopChargeShowsPowerEnteringThePackAndPreservesAbsentSamples() {
    func charging(_ value: Double?) -> Double? {
        let channel = PowerChannel(id: "battery-net", title: "", direction: "", source: "",
                                   volts: nil, amps: nil, watts: value)
        return Power(source: nil, batteryPercent: nil, isCharging: nil, adapterWatts: 100,
                     charger: nil, battery: nil, channels: [channel], portPower: [], soleInputPortID: nil).chargingWatts
    }
    #expect(charging(nil) == nil)
    #expect(charging(-10) == 0)
    #expect(charging(0) == 0)
    #expect(charging(31.5) == 31.5)
}
