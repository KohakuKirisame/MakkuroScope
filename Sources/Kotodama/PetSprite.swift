// SPDX-License-Identifier: AGPL-3.0-only

import Compression
import CoreGraphics
import Foundation

/// One identity per selection, shared by the floating panel and in-app portraits.
/// Only bundled resources can enter the packed reader. Imports use PetPackage.
public final class PetSprite: Sendable {
    private enum Source: Sendable {
        case builtIn(PackedPetAtlas)
        case imported(PetPackage)
    }

    private let source: Source
    public let name: String
    public let hasDirections: Bool

    public init(builtIn pet: BuiltInPet) throws {
        source = .builtIn(try PackedPetAtlas(url: pet.atlasURL, id: pet.id))
        name = pet.title
        hasDirections = true
    }

    public init(imported package: PetPackage) {
        source = .imported(package)
        name = package.name
        hasDirections = package.hasDirections
    }

    public func frame(_ index: Int) -> CGImage? {
        switch source {
        case .builtIn(let atlas): atlas.frame(index)
        case .imported(let package): package.frame(index)
        }
    }
}

/// KotodamaAtlasTool writes a little-endian header length, JSON metadata and
/// 88 independent LZ4 blocks. A frame owns only its decoded 192 × 208 pixels.
struct PackedPetAtlas: Sendable {
    private struct Header: Decodable {
        let version: Int
        let id: String
        let bitmap: UInt32
        let profile: Data
        let intent: Int32
        let interpolate: Bool
        let sizes: [Int]
    }

    private static let stride = 192 * 4
    private static let frameBytes = stride * 208
    private let data: Data
    private let blocks: [Range<Int>]
    private let space: CGColorSpace
    private let bitmap: CGBitmapInfo
    private let intent: CGColorRenderingIntent
    private let interpolate: Bool

    init(url: URL, id: String) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        guard data.count >= 4 else { throw PetError.sheet }
        let size = data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        guard (1...65_536).contains(size), size <= data.count - 4,
              let header = try? JSONDecoder().decode(Header.self, from: data[4..<(4 + size)]),
              header.version == 1, header.id == id, header.sizes.count == 88,
              let space = CGColorSpace(iccData: header.profile as CFData), space.model == .rgb,
              let intent = CGColorRenderingIntent(rawValue: header.intent) else { throw PetError.sheet }

        var index = 4 + size
        var blocks: [Range<Int>] = []
        for count in header.sizes {
            guard count > 0, count <= data.count - index else { throw PetError.sheet }
            blocks.append(index..<(index + count))
            index += count
        }
        guard index == data.count else { throw PetError.sheet }
        self.data = data
        self.blocks = blocks
        self.space = space
        self.bitmap = CGBitmapInfo(rawValue: header.bitmap)
        self.intent = intent
        self.interpolate = header.interpolate
    }

    func frame(_ index: Int) -> CGImage? {
        guard blocks.indices.contains(index) else { return nil }
        let range = blocks[index]
        // One spare byte detects a block larger than the fixed cell.
        var pixels = Data(count: Self.frameBytes + 1)
        let count = pixels.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                compression_decode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, destination.count,
                                          source.bindMemory(to: UInt8.self).baseAddress! + range.lowerBound,
                                          range.count, nil, COMPRESSION_LZ4)
            }
        }
        guard count == Self.frameBytes else { return nil }
        pixels.removeLast()
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: 192, height: 208, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Self.stride,
                       space: space, bitmapInfo: bitmap, provider: provider, decode: nil,
                       shouldInterpolate: interpolate, intent: intent)
    }
}
