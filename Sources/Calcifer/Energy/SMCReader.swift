// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import IOKit

/// Scoped read-only user client. The ABI has 80-byte requests and selector 2.
final class EnergySMC {
    private var connection: io_connect_t = 0
    private var formats: [UInt32: (size: UInt32, type: UInt32)] = [:]
    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }
    deinit { if connection != 0 { IOServiceClose(connection) } }

    /// Enumerate key names once per connection. Never issue SMC writes.
    func keyNames() -> [String]? {
        guard let count = read("#KEY")?.unsigned, count > 0, count <= 16_384 else { return nil }
        var request = [UInt8](repeating: 0, count: 80)
        request[42] = 8
        var names = Set<String>()
        for index in 0..<UInt32(count) {
            Self.put(index, into: &request, at: 44)
            guard let reply = call(request) else { continue }
            let bytes = reply.prefix(4).reversed()
            guard bytes.allSatisfy({ (32...126).contains($0) }) else { continue }
            names.insert(String(decoding: bytes, as: UTF8.self))
        }
        return names.sorted()
    }

    func read(_ name: String) -> SMCValue? {
        let chars = Array(name.utf8)
        guard chars.count == 4 else { return nil }
        let key = chars.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        var request = [UInt8](repeating: 0, count: 80)
        Self.put(key, into: &request, at: 0)
        if formats[key] == nil {
            request[42] = 9
            guard let metadata = call(request) else { return nil }
            let size = Self.word(metadata, at: 28)
            guard (1...32).contains(size) else { return nil }
            formats[key] = (size, Self.word(metadata, at: 32))
        }
        guard let (size, type) = formats[key] else { return nil }
        Self.put(size, into: &request, at: 28)
        Self.put(type, into: &request, at: 32)
        request[42] = 5 // read bytes
        guard let response = call(request) else { return nil }
        return SMCValue(type: type, bytes: Array(response[48..<(48 + Int(size))]))
    }
    private func call(_ request: [UInt8]) -> [UInt8]? {
        var response = [UInt8](repeating: 0, count: 80)
        var count = 80
        let status = request.withUnsafeBytes { input in
            response.withUnsafeMutableBytes { output in
                IOConnectCallStructMethod(connection, 2, input.baseAddress, 80, output.baseAddress, &count)
            }
        }
        guard status == KERN_SUCCESS, count == 80, response[40] == 0 else { return nil }
        return response
    }
    private static func put(_ value: UInt32, into bytes: inout [UInt8], at offset: Int) {
        for index in 0..<4 { bytes[offset + index] = UInt8(truncatingIfNeeded: value >> (index * 8)) }
    }
    private static func word(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << ($1 * 8) }
    }
}

struct SMCValue {
    let type: UInt32
    let bytes: [UInt8]
    var float: Double? {
        guard type == 0x666c7420, bytes.count == 4 else { return nil }
        let bits = bytes.enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << ($1.offset * 8) }
        let value = Double(Float(bitPattern: bits))
        return value.isFinite ? value : nil
    }
    var unsigned: UInt64? {
        guard !bytes.isEmpty, bytes.count <= 8 else { return nil }
        return bytes.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }
    var identity: String? {
        guard bytes.count == 16, bytes.contains(where: { $0 != 0 }) else { return nil }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

struct EnergySMCChannel {
    let identity: String
    let voltage: Double?
    let current: Double?
    let present: Bool?
    let contract: PowerContract?
}
