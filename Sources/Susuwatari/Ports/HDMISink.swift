// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Capabilities advertised by the sink visible to macOS, possibly through
/// an adapter. EDID contains neither a cable certification nor a live rate.
public struct HDMISink: Encodable, Equatable, Sendable {
    public let blocks: [String]
    public let maximumTMDSClockMHz: Int?
    public let maximumTMDSCharacterRateMHz: Int?
    public let maximumFRLGbps: Int?
    public let supportsSCDC: Bool?
    public let supportsDSC: Bool?

    public var fields: [HardwareField] {
        var result = [HardwareField("HDMI sink blocks (EDID)", blocks.joined(separator: ", "))]
        if let clock = maximumTMDSClockMHz {
            result.append(.init("Sink TMDS clock limit (EDID)", "\(clock) MHz"))
        }
        if let rate = maximumTMDSCharacterRateMHz {
            result.append(.init("Sink TMDS character rate limit (EDID)", "\(rate) MHz"))
        }
        if let rate = maximumFRLGbps {
            result.append(.init("Sink FRL limit (EDID)", rate == 0 ? "Unsupported" : "\(rate) Gb/s"))
        }
        if let supportsSCDC { result.append(.init("Sink SCDC support (EDID)", portYes(supportsSCDC))) }
        if let supportsDSC { result.append(.init("Sink DSC support (EDID)", portYes(supportsDSC))) }
        return result
    }

    static func decode(_ edid: Data?) -> Self? {
        guard let edid, edid.count >= 256, edid.count <= 256 * 128,
              edid.starts(with: [0, 255, 255, 255, 255, 255, 255, 0]) else { return nil }
        let bytes = Array(edid)
        guard edid.count == (Int(bytes[126]) + 1) * 128 else { return nil }
        var legacy: [UInt8]?
        var forum: [UInt8]?
        var blocks: [String] = []
        for start in stride(from: 0, to: bytes.count, by: 128) {
            let block = bytes[start..<(start + 128)]
            guard block.reduce(UInt8(0), &+) == 0 else { return nil }
            guard start != 0, bytes[start] == 0x02, bytes[start + 1] >= 3 else { continue }
            let end = Int(bytes[start + 2])
            if end == 0 { continue }
            guard (4...127).contains(end) else { return nil }
            var cursor = start + 4
            while cursor < start + end {
                let tag = bytes[cursor] >> 5
                let length = Int(bytes[cursor] & 31)
                cursor += 1
                guard cursor + length <= start + end else { return nil }
                let payload = bytes[cursor..<(cursor + length)]
                cursor += length
                // CTA vendor blocks store the IEEE OUI least-significant byte first.
                if tag == 3 && payload.starts(with: [0x03, 0x0C, 0x00]) {
                    guard length >= 5, legacy == nil else { return nil }
                    legacy = Array(payload)
                    blocks.append("HDMI VSDB")
                } else if (tag == 3 && payload.starts(with: [0xD8, 0x5D, 0xC4])) ||
                            (tag == 7 && payload.first == 0x79) {
                    // HDMI Forum VSDB and Sink Capability Data Block share
                    // the same layout from the fourth payload byte onward.
                    guard length >= 7, forum == nil else { return nil }
                    forum = Array(payload)
                    blocks.append(tag == 3 ? "HF-VSDB" : "HF-SCDB")
                }
            }
        }
        guard !blocks.isEmpty else { return nil }
        // A zero TMDS field is unspecified. FRL code zero explicitly excludes FRL.
        let clock = legacy.flatMap { $0.count >= 7 && $0[6] > 0 ? Int($0[6]) * 5 : nil }
        let characterRate = forum.flatMap { (69...120).contains($0[4]) ? Int($0[4]) * 5 : nil }
        let frl = forum.flatMap { payload -> Int? in
            let rates = [0, 9, 18, 24, 32, 40, 48, 64, 80, 96]
            let code = Int(payload[6] >> 4)
            return rates.indices.contains(code) ? rates[code] : nil
        }
        return Self(blocks: blocks, maximumTMDSClockMHz: clock, maximumTMDSCharacterRateMHz: characterRate,
                    maximumFRLGbps: frl, supportsSCDC: forum.map { $0[5] & 0x80 != 0 },
                    supportsDSC: forum.flatMap { $0.count >= 11 ? $0[10] & 0x80 != 0 : nil })
    }
}
