// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Susuwatari

/// A measurement, independent of advertised ratings and negotiated limits.
public struct PowerChannel: Encodable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let direction: String
    public let source: String
    public let volts: Double?
    public let amps: Double?
    /// Positive along direction; battery-net alone is positive charging / negative discharging.
    public let watts: Double?
}

public struct PowerContract: Encodable, Sendable {
    public let volts: Double?
    public let amps: Double?
    public let watts: Double?
    public let source: String
    /// Only populated when the provider explicitly identifies a fixed supply PDO.
    public let fixedVoltage: Bool?
}

public struct PortPower: Encodable, Identifiable, Sendable {
    public let portID: String
    public var id: String { portID }
    public let role: String?
    public let connected: Bool?
    public let advertisedOptions: [PowerContract]?
    public let selectedContract: PowerContract?
    /// The SMC contract is exposed independently; it never replaces the selected registry PDO.
    public let controllerContract: PowerContract?
    public let output: PowerChannel?
    public var fixedContractVolts: Double? {
        selectedContract?.fixedVoltage == true ? selectedContract?.volts : nil
    }
}

public struct ChargerIdentity: Encodable, Sendable {
    public let name: String?
    public let manufacturer: String?
    public let description: String?
    public let model: String?
    public let reportedWatts: Double?
    public let advertisedOptions: [PowerContract]?
}

public struct BatteryStatus: Encodable, Sendable {
    public let installed: Bool?
    public let health: String?
    public let healthPercent: Double?
    public let cycleCount: Int?
    public let designCapacityMAh: Int?
    public let fullChargeCapacityMAh: Int?
    public let remainingCapacityMAh: Int?
    public let temperatureCelsius: Double?
    public let fullyCharged: Bool?
    public let externalConnected: Bool?
    public let externalChargeCapable: Bool?
    public let chargeCurrentLimitAmps: Double?
    public let chargeVoltageLimitVolts: Double?
    public let notChargingReason: UInt64?
    public let slowChargingReason: UInt64?
    public let inhibitReason: UInt64?
    public let thermallyLimitedSeconds: Int?
    public var limitationDescription: String? {
        guard let notChargingReason else { return nil }
        if notChargingReason == 0 { return "No inhibition reported" }
        if notChargingReason & ((1 << 24) | (1 << 55)) != 0 {
            return "Battery health hold; additional flags: 0x" + String(notChargingReason, radix: 16)
        }
        return "Firmware reason 0x" + String(notChargingReason, radix: 16)
    }
}

extension Power {
    public var detailSections: [HardwareSection] {
        var sections: [HardwareSection] = []
        if let charger {
            sections.append(HardwareSection("Charger identity and reported rating", [
                HardwareField("Name", charger.name), HardwareField("Manufacturer", charger.manufacturer),
                HardwareField("Description", charger.description), HardwareField("Model", charger.model),
                HardwareField("Reported rating", unit(charger.reportedWatts, "W")),
                HardwareField("Advertised PD menu", charger.advertisedOptions.map { $0.map(contractText).joined(separator: "; ") })
            ]))
        }
        if let battery {
            sections.append(HardwareSection("Battery and charging limits", [
                HardwareField("Battery installed", yesNo(battery.installed)),
                HardwareField("Battery condition", battery.health), HardwareField("Full / design capacity", unit(battery.healthPercent, "%")),
                HardwareField("Cycles", battery.cycleCount.map(String.init)),
                HardwareField("Design capacity", battery.designCapacityMAh.map { "\($0) mAh" }),
                HardwareField("Full charge capacity", battery.fullChargeCapacityMAh.map { "\($0) mAh" }),
                HardwareField("Remaining capacity", battery.remainingCapacityMAh.map { "\($0) mAh" }),
                HardwareField("Battery temperature · SMC TB0T", unit(battery.temperatureCelsius, "°C")),
                HardwareField("Fully charged", yesNo(battery.fullyCharged)),
                HardwareField("External supply connected", yesNo(battery.externalConnected)),
                HardwareField("Supply can charge", yesNo(battery.externalChargeCapable)),
                HardwareField("Charge current limit", unit(battery.chargeCurrentLimitAmps, "A")),
                HardwareField("Charge voltage limit", unit(battery.chargeVoltageLimitVolts, "V")),
                HardwareField("Charge limitation", battery.limitationDescription),
                HardwareField("Slow charging flags", battery.slowChargingReason.map { "0x" + String($0, radix: 16) }),
                HardwareField("Inhibit flags", battery.inhibitReason.map { "0x" + String($0, radix: 16) }),
                HardwareField("Thermally limited time", battery.thermallyLimitedSeconds.map { "\($0) s" })
            ]))
        }
        for port in portPower {
            sections.append(HardwareSection("\(port.portID) power delivery", [
                HardwareField("Role", port.role), HardwareField("Connected", yesNo(port.connected)),
                HardwareField("Advertised PD options", port.advertisedOptions.map { $0.map(contractText).joined(separator: "; ") }),
                HardwareField("Selected PD option", port.selectedContract.map(contractText)),
                HardwareField("SMC negotiated limit", port.controllerContract.map(contractText)),
                HardwareField("Fixed contract voltage", unit(port.fixedContractVolts, "V"))
            ]))
        }
        for channel in channels {
            sections.append(HardwareSection(channel.title, [
                HardwareField("Direction", channel.direction), HardwareField("Source", channel.source),
                HardwareField("Measured voltage", unit(channel.volts, "V")),
                HardwareField("Measured current", unit(channel.amps, "A")),
                HardwareField("Power", unit(channel.watts, "W"))
            ]))
        }
        return sections
    }
}

private func yesNo(_ value: Bool?) -> String? { value.map { $0 ? "Yes" : "No" } }
private func unit(_ value: Double?, _ unit: String) -> String? { value.map { String(format: "%.2f %@", $0, unit) } }
private func contractText(_ contract: PowerContract) -> String {
    [unit(contract.volts, "V"), unit(contract.amps, "A"), unit(contract.watts, "W")].compactMap { $0 }.joined(separator: " / ")
}
