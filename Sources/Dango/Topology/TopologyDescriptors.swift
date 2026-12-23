// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import IOKit
import IOUSBHost

/// Reads descriptors through one native API without capture, seize, reset or configuration changes.
/// String descriptors and raw BOS payloads are deliberately excluded: they can contain identifiers.
func topologyDescriptors(_ service: io_service_t, speedMbps: Double?) -> [String: String] {
    let host: IOUSBHostDevice
    do { host = try IOUSBHostDevice(__ioService: service, options: [], queue: nil, interestHandler: nil) }
    catch { return ["IOUSBHost descriptors": "Unavailable (descriptor connection denied)"] }
    defer { host.destroy() }
    var result: [String: String] = [:]
    if let descriptor = host.deviceDescriptor?.pointee {
        result["IOUSBHost device descriptor"] = "USB BCD 0x\(String(UInt16(littleEndian: descriptor.bcdUSB), radix: 16)); class \(descriptor.bDeviceClass)/\(descriptor.bDeviceSubClass)/\(descriptor.bDeviceProtocol); configurations \(descriptor.bNumConfigurations); EP0 raw packet size \(descriptor.bMaxPacketSize0)"
    } else { result["IOUSBHost device descriptor"] = "Unavailable" }
    if let configuration = host.configurationDescriptor {
        let count = Int(UInt16(littleEndian: configuration.pointee.wTotalLength))
        if count >= 9 && count <= 65_535 {
            let bytes = Array(UnsafeBufferPointer(start: UnsafeRawPointer(configuration).assumingMemoryBound(to: UInt8.self), count: count))
            result.merge(USBTopology.configurationFields(bytes, speedMbps: speedMbps)) { _, current in current }
        } else { result["IOUSBHost configuration"] = "Invalid descriptor length" }
    } else { result["IOUSBHost configuration"] = "Unavailable or unconfigured" }
    if let bos = host.capabilityDescriptors {
        let count = Int(UInt16(littleEndian: bos.pointee.wTotalLength))
        if count >= 5 && count <= 65_535 {
            let bytes = Array(UnsafeBufferPointer(start: UnsafeRawPointer(bos).assumingMemoryBound(to: UInt8.self), count: count))
            var offset = Int(bytes[0]), types: [String] = []
            while offset >= 5 && offset + 3 <= bytes.count {
                let size = Int(bytes[offset]); guard size >= 3 && offset + size <= bytes.count else { break }
                if bytes[offset + 1] == 16 { types.append(String(bytes[offset + 2])) }
                offset += size
            }
            result["IOUSBHost BOS capability types"] = types.joined(separator: ", ")
        }
    } else { result["IOUSBHost BOS"] = "Unavailable" }
    return result
}

extension USBTopology {
    static func configurationFields(_ bytes: [UInt8], speedMbps: Double?) -> [String: String] {
        guard bytes.count >= 9, bytes[0] >= 9, bytes[1] == 2 else { return ["IOUSBHost configuration": "Invalid descriptor"] }
        let total = Int(bytes[2]) | Int(bytes[3]) << 8
        guard total >= Int(bytes[0]), total <= bytes.count else { return ["IOUSBHost configuration": "Truncated descriptor"] }
        var result = ["IOUSBHost configuration": "Value \(bytes[5]); \(bytes[4]) interfaces; \(bytes[7] & 0x40 != 0 ? "self-powered" : "bus-powered"); remote wake \(bytes[7] & 0x20 != 0 ? "supported" : "unsupported")"]
        if let speedMbps {
            result["Configuration requested maximum"] = "\(Int(bytes[8]) * (speedMbps >= 5_000 ? 8 : 2)) mA (descriptor, not measured)"
        } else { result["Configuration bMaxPower"] = "\(bytes[8]) raw units; link speed unavailable" }
        var offset = Int(bytes[0]), interface = "", endpoints = 0
        while offset + 2 <= total {
            let size = Int(bytes[offset]); guard size >= 2 && offset + size <= total else { result["Descriptor chain"] = "Malformed"; break }
            let type = bytes[offset + 1]
            if type == 4 && size >= 9 {
                interface = "Interface \(bytes[offset + 2]) alternate \(bytes[offset + 3])"
                result[interface] = "Class \(bytes[offset + 5])/\(bytes[offset + 6])/\(bytes[offset + 7]); \(bytes[offset + 4]) endpoints"
            } else if type == 5 && size >= 7 {
                let packet = Int(bytes[offset + 4]) | Int(bytes[offset + 5]) << 8
                result["\(interface) endpoint \(endpoints)"] = "Address 0x\(String(bytes[offset + 2], radix: 16)); attributes \(bytes[offset + 3]); wMaxPacketSize \(packet); interval \(bytes[offset + 6])"
                endpoints += 1
            }
            offset += size
        }
        return result
    }
}
