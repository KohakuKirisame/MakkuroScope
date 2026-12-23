// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import IOKit

struct PortRootHealth {
    let identity: PortIdentity
    let node: String
    let faults: [String: UInt64]
    let fields: [HardwareField]
    let connectionFindings: [String]

    static func parse(node: String, path: String, statistics: [String: Any]) -> Self? {
        // Firmware root names identify native HS/SS paths; accessory controllers are excluded.
        guard node.range(of: #"^usb-drd[0-9]+-port-(hs|ss)$"#, options: .regularExpression) != nil,
              let leaf = path.split(separator: "/").last else { return nil }
        let pieces = leaf.split(separator: "@")
        guard pieces.count == 2, pieces[0] == "Port-USB-C", let number = Int(pieces[1], radix: 16), number > 0 else { return nil }
        let keys = [("enumeration", "Enumeration failures", "kPortStatEnumerationFailureCount"),
                    ("address", "Address failures", "kPortStatAddressFailureCount"),
                    ("link", "Link errors", "kPortStatEOF2ViolationCount"),
                    ("training", "USB 3 link failures", "kPortStatUSB3LinkFailureCount")]
        var faults: [String: UInt64] = [:], fields: [HardwareField] = [], findings: [String] = []
        for (suffix, label, property) in keys {
            guard let count = PortValue.uint(statistics[property]) else { continue }
            faults["\(node)/\(suffix)"] = count
            fields.append(HardwareField("\(node): \(label)", String(count)))
        }
        for (label, property) in [("Connections", "kPortStatConnectCount"), ("Overcurrent events", "kPortStatOverCurrentCount"),
                                  ("Remote wakes", "kPortStatRemoteWakeCount")] {
            if let count = PortValue.uint(statistics[property]) { fields.append(HardwareField("\(node): \(label)", String(count))) }
        }
        // These are current-device/current-connection counters, distinct from lifetime totals.
        if let n = PortValue.uint(statistics["kPortStatUSB3LinkFailureCountForDevice"]), n > 0 {
            findings.append("\(node) reports \(n) USB 3 link-training failures for the attached device.")
        }
        if let n = PortValue.uint(statistics["kPortStatEOF2ViolationCurrentConnectCount"]), n > 0 {
            findings.append("\(node) reports \(n) link errors during the current connection.")
        }
        return Self(identity: PortIdentity(kind: .usbC, number: number), node: node, faults: faults, fields: fields, connectionFindings: findings)
    }
    static func capture() -> [PortIdentity: [Self]] {
        let rows: [Self] = RegistryEntry.collect("AppleUSBHostPort") { entry in
            var buffer = [CChar](repeating: 0, count: 128)
            guard IORegistryEntryGetName(entry.handle, &buffer) == KERN_SUCCESS,
                  let path = entry.property("UsbIOPort") as? String,
                  let statistics = entry.property("port-statistics") as? [String: Any] else { return nil }
            let node = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return parse(node: node, path: path, statistics: statistics)
        } ?? []
        // Duplicate firmware names are unsafe for historical attribution.
        let unique = Dictionary(grouping: rows, by: \.node).values.compactMap { $0.count == 1 ? $0[0] : nil }
        return Dictionary(grouping: unique, by: \.identity).mapValues { $0.sorted { $0.node < $1.node } }
    }
}
