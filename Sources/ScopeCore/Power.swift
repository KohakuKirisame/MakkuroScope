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

    static func capture() -> Self? {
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
        for handle in handles ?? [] {
            guard let details = IOPSGetPowerSourceDescription(info, handle)?
                .takeUnretainedValue() as? [String: Any],
                details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                details[kIOPSIsPresentKey] as? Bool != false else { continue }
            percent = percentage(
                current: details[kIOPSCurrentCapacityKey] as? Int,
                maximum: details[kIOPSMaxCapacityKey] as? Int
            )
            charging = details[kIOPSIsChargingKey] as? Bool
            break
        }
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        let watts = adapter?[kIOPSPowerAdapterWattsKey] as? Int
        return Self(source: source, batteryPercent: percent, isCharging: charging,
                    adapterWatts: watts.flatMap { $0 > 0 ? $0 : nil })
    }

    static func percentage(current: Int?, maximum: Int?) -> Int? {
        guard let current, let maximum, maximum > 0, (0...maximum).contains(current) else { return nil }
        return Int((100 * Double(current) / Double(maximum)).rounded())
    }
}
