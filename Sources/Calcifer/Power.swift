// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import IOKit.ps

public struct Power: Encodable, Sendable {
    public enum Source: String, Encodable, Sendable {
        case ac = "AC"
        case battery = "Battery"
        case ups = "UPS"
    }

    public let source: Source?
    public let batteryPercent: Int?
    public let isCharging: Bool?
    /// Adapter information supplied by macOS, distinct from real-time consumption.
    public let adapterWatts: Int?

    public let charger: ChargerIdentity?
    public let battery: BatteryStatus?
    public let channels: [PowerChannel]
    public let portPower: [PortPower]
    public let soleInputPortID: String?

    /// The positive component of measured battery flow. A discharging pack
    /// receives zero charging power. A missing fuel-gauge sample is unknown.
    public var chargingWatts: Double? {
        guard let net = channels.first(where: { $0.id == "battery-net" })?.watts, net.isFinite else { return nil }
        return max(0, net)
    }

    static func capture(smc: EnergySMC?) -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return nil }
        let source: Source?
        switch IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? {
        case kIOPMACPowerKey: source = .ac
        case kIOPMBatteryPowerKey: source = .battery
        case kIOPMUPSPowerKey: source = .ups
        default: source = nil
        }

        let handles = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [AnyObject]
        var percent: Int?
        var charging: Bool?
        var condition: String?
        for handle in handles ?? [] {
            guard let details = IOPSGetPowerSourceDescription(info, handle)?
                .takeUnretainedValue() as? [String: Any],
                details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                details[kIOPSIsPresentKey] as? Bool != false else { continue }
            percent = percentage(
                current: details[kIOPSCurrentCapacityKey] as? Int,
                maximum: details[kIOPSMaxCapacityKey] as? Int
            )
            condition = details[kIOPSBatteryHealthKey] as? String
            charging = details[kIOPSIsChargingKey] as? Bool
            break
        }
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        let watts = adapter?[kIOPSPowerAdapterWattsKey] as? Int
        let energy = EnergyReader.capture(onAC: source == .ac, condition: condition, smc: smc)
        return Self(source: source, batteryPercent: percent, isCharging: charging,
                    adapterWatts: watts.flatMap { $0 >= 0 ? $0 : nil },
                    charger: energy.charger, battery: energy.battery, channels: energy.channels,
                    portPower: energy.ports, soleInputPortID: energy.soleInputPortID)
    }

    static func percentage(current: Int?, maximum: Int?) -> Int? {
        guard let current, let maximum, maximum > 0, (0...maximum).contains(current) else { return nil }
        return Int((100 * Double(current) / Double(maximum)).rounded())
    }
}
