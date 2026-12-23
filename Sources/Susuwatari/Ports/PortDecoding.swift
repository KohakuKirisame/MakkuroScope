// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CoreFoundation
import CryptoKit

/// Strict property decoding preserves absent values and actual numeric zeroes.
enum PortValue {
    static func uint(_ value: Any?) -> UInt64? {
        guard let value, CFGetTypeID(value as CFTypeRef) == CFNumberGetTypeID(),
              let n = value as? NSNumber else { return nil }
        return UInt64(exactly: n)
    }
    static func int(_ value: Any?) -> Int? { uint(value).flatMap(Int.init(exactly:)) }
    static func bool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        if CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID() { return value as? Bool }
        guard let n = uint(value), n <= 1 else { return nil }
        return n == 1
    }
    static func text(_ value: Any?) -> String? {
        guard let s = value as? String, !s.isEmpty,
              s.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return String(s.prefix(256))
    }
    static func scalar(_ value: Any?) -> String? {
        if let n = uint(value) { return String(n) }
        return text(value)
    }
    static func words(_ value: Any?) -> [UInt32]? {
        guard let array = value as? [Any] else { return nil }
        var result: [UInt32] = []
        for item in array {
            if let d = item as? Data, d.count == 4 {
                result.append(d.enumerated().reduce(UInt32(0)) { $0 | (UInt32($1.element) << ($1.offset * 8)) })
            } else if let n = uint(item).flatMap(UInt32.init(exactly:)) { result.append(n) }
            else { return nil } // Never compact invalid words: that changes VDO positions.
        }
        return result
    }
    static func rate(_ value: Any?) -> Double? {
        guard let text = text(value)?.lowercased(),
              let pattern = try? NSRegularExpression(pattern: #"^\s*([0-9]+(?:\.[0-9]+)?)\s*(gbps|gb/s|mbps|mb/s)"#),
              let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let numberRange = Range(match.range(at: 1), in: text),
              let unitRange = Range(match.range(at: 2), in: text),
              let rate = Double(text[numberRange]), rate.isFinite else { return nil }
        return text[unitRange].hasPrefix("m") ? rate / 1_000 : rate
    }
    static func kind(_ value: Any?) -> Port.Kind? {
        switch text(value) { case "USB-C": .usbC; case "MagSafe", "MagSafe 3": .magSafe; default: nil }
    }
}

enum PortCableDecoder {
    static func decode(metadata: [String: Any], revision: Int?, serial: String?) -> PortCable? {
        guard let words = PortValue.words(metadata["VDOs"]), let header = words.first else { return nil }
        let type = (header >> 27) & 7
        // SOP' also carries VCONN-powered devices: their VDO layout is different.
        guard type == 3 || type == 4 else { return nil }
        let vendor = UInt16(header & 0xFFFF)
        let product = words.count > 2 ? UInt16(words[2] >> 16) : nil
        let xid = words.count > 1 ? words[1] : nil
        var current: Double?, voltage: Double?, power: Double?, speed: Double?
        var fields: [HardwareField] = [HardwareField("Manufacturer", PortValue.text(metadata["Manufacturer Name"])),
            HardwareField("Product", PortValue.text(metadata["Product Name"])),
            HardwareField("Device release (BCD)", PortValue.uint(metadata["bcdDevice"]).map { String(format: "%04llX", $0) }),
            HardwareField("USB-PD revision (reported)", revision.map(String.init)),
            HardwareField("USB communication host", portYes(header & (1 << 31) != 0)),
            HardwareField("USB communication device", portYes(header & (1 << 30) != 0)),
            HardwareField("Alternate mode support", portYes(header & (1 << 26) != 0))]
        var warnings: [String] = []
        if words.count > 3 {
            let vdo = words[3], currentCode = (vdo >> 5) & 3, speedCode = vdo & 7
            if currentCode == 1 { current = 3 } else if currentCode == 2 { current = 5 }
            if currentCode == 3 { warnings.append("Cable current declaration uses a reserved encoding.") }
            fields.append(HardwareField("Current capability encoding", String(currentCode)))
            switch speedCode {
            case 0: speed = 0.48
            case 1: speed = 5
            case 2: speed = 10
            case 3: fields.append(HardwareField("Speed declaration", "Encoding 3: PD revision does not distinguish 20 / 40 Gb/s"))
            case 4 where revision == 3: speed = 80
            default: warnings.append("Cable speed declaration is unsupported for the reported PD revision.")
            }
            let voltageCode = (vdo >> 9) & 3
            if revision == 2 { voltage = 20 }
            if revision == 3 {
                switch voltageCode { case 0: voltage = 20; case 3: voltage = 50; default: break }
            }
            let epr = type == 3 ? vdo & (1 << 17) != 0 : nil
            let carriesVBUS = type == 3 || vdo & (1 << 4) != 0
            if let current, let voltage, carriesVBUS {
                // 50 V is insulation rating; USB-PD delivery stops at 48 V.
                if voltage <= 20 { power = current * voltage }
                else if epr == true || (type == 4 && ((vdo >> 21) & 7) == 3) { power = current * 48 }
            }
            if type == 3 && vdo & 0x18 != 0 { warnings.append("Passive cable declaration contains active-layout bits; cable type is inconsistent.") }
            if epr == true && voltage != 50 { warnings.append("EPR declaration conflicts with the VBUS rating.") }
            fields += [HardwareField("Cable VDO version code", String((vdo >> 21) & 7)),
                HardwareField("Connector declaration", ["Type-A", "Type-B", "Type-C", "Captive"][Int((vdo >> 18) & 3)]),
                HardwareField("Latency code", String((vdo >> 13) & 15)),
                HardwareField("Termination code", String((vdo >> 11) & 3)),
                HardwareField("EPR capable", portYes(epr)), HardwareField("VBUS passes through cable", portYes(carriesVBUS))]
            if type == 4 && words.count > 4 {
                let a = words[4]
                fields += [HardwareField("Medium", a & (1 << 10) == 0 ? "Copper" : "Optical"),
                    HardwareField("Active element", a & (1 << 9) == 0 ? "Redriver" : "Retimer"),
                    HardwareField("USB4 supported", portYes(a & (1 << 8) == 0)),
                    HardwareField("USB 3.2 supported", portYes(a & (1 << 4) == 0)),
                    HardwareField("USB 2.0 supported", portYes(a & (1 << 5) == 0)),
                    HardwareField("Two lanes supported", portYes(a & (1 << 3) != 0)),
                    HardwareField("Maximum operating temperature (declared)", "\(a >> 24) °C")]
            }
        }
        return PortCable(profileKey: profileKey(serial: serial, vendor: vendor, product: product), vendorID: vendor,
            productID: product, xid: xid, productType: type == 3 ? "Passive cable" : "Active cable",
            maxCurrentAmps: current, maxVoltageVolts: voltage, ratedPowerWatts: power, maxDataGbps: speed,
            supportsVideo: PortValue.bool(metadata["DisplayPort Supported"]), identity: fields, warnings: warnings)
    }
    static func sessionKey(_ value: Any?) -> String? {
        guard let text = PortValue.text(value), let uuid = UUID(uuidString: text),
              uuid.uuidString != "00000000-0000-0000-0000-000000000000" else { return nil }
        return SHA256.hash(data: Data(uuid.uuidString.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func profileKey(serial: String?, vendor: UInt16?, product: UInt16?) -> String? {
        guard let serial, let vendor, let product,
              serial.count >= 4, serial.count <= 256,
              serial.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              !["unknown", "none", "n/a", "default"].contains(serial.lowercased()),
              !serial.allSatisfy({ $0 == "0" || $0 == " " }) else { return nil }
        let data = Data("MakkuroScope cable identity v1\u{0}\(vendor)\u{0}\(product)\u{0}\(serial)".utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
