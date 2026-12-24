// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// ImageIO decodes AVIF. For an elementary AV1 still, provide the same item
/// framing in memory without transcoding the compressed picture.
/// AV1 bitstream §5.5 and AV1 Image File Format §2.1.
enum AV1Still {
    private struct Header {
        let data: Data
        var position = 0

        mutating func read(_ count: Int) throws -> Int {
            guard position + count <= data.count * 8 else { throw Wallpaper.invalid }
            var value = 0
            for _ in 0..<count {
                let byte = data[position / 8]
                value = (value << 1) | Int((byte >> (7 - position % 8)) & 1)
                position += 1
            }
            return value
        }

        mutating func properties() throws -> Data {
            let profile = try read(3)
            let stillPicture = try read(1) == 1
            let reduced = try read(1) == 1
            guard profile <= 2, !reduced || stillPicture else { throw Wallpaper.invalid }
            var level = 0, tier = 0
            if reduced {
                level = try read(5)
            } else {
                // A still has no timing model or sequence of video frames.
                guard try read(1) == 0 else { throw Wallpaper.invalid }
                let delay = try read(1)
                let points = try read(5) + 1
                for index in 0..<points {
                    _ = try read(12)
                    let code = try read(5)
                    let high = code > 7 ? try read(1) : 0
                    if index == 0 { level = code; tier = high }
                    if delay == 1, try read(1) == 1 { _ = try read(4) }
                }
            }
            let wx = try read(4) + 1, hy = try read(4) + 1
            let width = try read(wx) + 1, height = try read(hy) + 1
            guard width <= 100_000_000 / height else { throw Wallpaper.invalid }
            if !reduced, try read(1) == 1 { _ = try read(7) }
            _ = try read(3)
            if !reduced {
                _ = try read(4)
                let orderHint = try read(1)
                if orderHint == 1 { _ = try read(2) }
                let tools = try read(1) == 1 ? 2 : try read(1)
                if tools > 0, try read(1) == 0 { _ = try read(1) }
                if orderHint == 1 { _ = try read(3) }
            }
            _ = try read(3)
            let high = try read(1)
            let twelve = profile == 2 && high == 1 ? try read(1) : 0
            let mono = profile == 1 ? 0 : try read(1)
            let rgb = try read(1) == 1 ? try read(24) == 0x010D00 : false
            var x = 1, y = 1, position = 0
            if mono == 0 {
                if rgb { x = 0; y = 0 }
                else {
                    _ = try read(1)
                    if profile == 1 { x = 0; y = 0 }
                    if profile == 2 {
                        x = twelve == 1 ? try read(1) : 1
                        y = twelve == 1 && x == 1 ? try read(1) : 0
                    }
                    if x == 1 && y == 1 { position = try read(2) }
                }
            }
            let flags = (tier << 7) | (high << 6) | (twelve << 5) | (mono << 4) | (x << 3) | (y << 2) | position
            let channels = mono == 1 ? 1 : 3
            let bits = UInt8(8 + 2 * high + 2 * twelve)
            let spatial = box("ispe", number(0) + number(width) + number(height))
            let pixels = box("pixi", number(0) + Data([UInt8(channels)]) + Data(repeating: bits, count: channels))
            let config = box("av1C", Data([0x81, UInt8(profile << 5 | level), UInt8(flags), 0]))
            return box("ipco", spatial + pixels + config)
        }
    }

    private static func number(_ integer: Int) -> Data {
        withUnsafeBytes(of: UInt32(integer).bigEndian) { Data($0) }
    }
    private static func box(_ type: String, _ contents: Data) -> Data {
        number(contents.count + 8) + Data(type.utf8) + contents
    }

    static func container(_ source: Data) throws -> Data {
        // Low-overhead OBU stream, with optional temporal delimiter.
        var start = 0
        if source.starts(with: [0x12, 0]) { start = 2 }
        guard source.count >= start + 3, source[start] == 0x0A else { throw Wallpaper.invalid }
        var size = 0, cursor = start + 1
        for offset in 0..<8 {
            guard cursor < source.count else { throw Wallpaper.invalid }
            let byte = source[cursor]
            cursor += 1
            size |= Int(byte & 127) << (7 * offset)
            if byte < 128 { break }
            if offset == 7 { throw Wallpaper.invalid }
        }
        guard size > 0, size <= 4096, size < source.count - cursor else { throw Wallpaper.invalid }
        var sequence = Header(data: source.subdata(in: cursor..<(cursor + size)))
        let properties = try sequence.properties()
        let picture = source.dropFirst(start)
        let brand = box("ftyp", Data("avif".utf8) + number(0) + Data("avifmif1miaf".utf8))
        let handler = box("hdlr", number(0) + number(0) + Data("pict".utf8) + Data(repeating: 0, count: 13))
        let primary = box("pitm", number(0) + Data([0, 1]))
        let info = box("infe", Data([2,0,0,0,0,1,0,0]) + Data("av01".utf8) + Data([0]))
        let items = box("iinf", number(0) + Data([0,1]) + info)
        let association = box("ipma", number(0) + number(1) + Data([0,1,3,1,2,0x83]))
        let props = box("iprp", properties + association)
        let prefix = number(0) + handler + primary
        func meta(_ offset: Int) -> Data {
            let location = Data([0,0,0,0,0x44,0,0,1,0,1,0,0,0,1]) + number(offset) + number(picture.count)
            return box("meta", prefix + box("iloc", location) + items + props)
        }
        let offset = brand.count + meta(0).count + 8
        return brand + meta(offset) + box("mdat", Data(picture))
    }
}
