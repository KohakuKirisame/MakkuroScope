// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// AppleSmartBattery publishes a controller array without physical port numbers.
/// Rank is a hypothesis, exposed as such and kept out of the measured fault score.
struct ControllerCounters {
    let rows: [HardwareField]

    static func capture(for keys: [PortIdentity]) -> [PortIdentity: Self] {
        let arrays = RegistryEntry.collect("AppleSmartBattery") { entry in
            entry.property("PortControllerInfo") as? [[String: Any]]
        }
        guard let arrays, arrays.count == 1, let reports = arrays.first else { return [:] }
        let usb = keys.filter { $0.kind == .usbC }.sorted { $0.number < $1.number }
        let magSafe = keys.filter { $0.kind == .magSafe }
        var order = usb
        if reports.count == usb.count + 1, magSafe.count == 1 { order += magSafe }
        guard order.count == reports.count else { return [:] }
        let metrics = [
            ("Hard resets", "HardResetCount"), ("Short detections", "ShortDetectCount"),
            ("Data role swap failures", "DataRoleSwapFailCount"), ("Power role swap failures", "PwrRoleSwapFailCount"),
            ("I²C errors", "I2cErrCount"), ("Recovery events", "HvEnRecoveryCount"),
            ("Rejected requests", "SrdoRejectCount"), ("VDO errors", "VdoFailCount"),
            ("Controller attaches", "AttachCount"), ("Controller detaches", "DetachCount")
        ]
        var result: [PortIdentity: Self] = [:]
        for (index, key) in order.enumerated() {
            let rows = metrics.compactMap { name, suffix -> HardwareField? in
                guard let total = PortValue.uint(reports[index]["PortController" + suffix]) else { return nil }
                return HardwareField(name, String(total))
            }
            if !rows.isEmpty {
                result[key] = Self(rows: [.init("Port association", "Inferred from controller order · slot \(index + 1)")] + rows)
            }
        }
        return result
    }
}
