// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ImageIO

// Only the checked-in version 2 sheets go through this build tool. Keep their
// native pixel format and color profile so cropping never changes the artwork.
private struct Manifest: Decodable {
    let id: String
    let spriteVersionNumber: Int
    let spritesheetPath: String
}

private struct Header: Encodable {
    let version = 1
    let id: String
    let bitmap: UInt32
    let profile: Data
    let intent: Int32
    let interpolate: Bool
    let sizes: [Int]
}

private func pack(folder: URL, output: URL) throws {
    let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: folder.appending(path: "pet.json")))
    guard manifest.id == folder.lastPathComponent, manifest.spriteVersionNumber == 2,
          manifest.spritesheetPath == "spritesheet.png",
          let source = CGImageSourceCreateWithURL(folder.appending(path: manifest.spritesheetPath) as CFURL, nil),
          CGImageSourceGetCount(source) == 1,
          let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
          CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
          image.width == 1536, image.height == 2288, image.bitsPerPixel == 32, image.bitsPerComponent == 8,
          image.decode == nil, image.colorSpace?.model == .rgb, let profile = image.colorSpace?.copyICCData(),
          let pixels = image.dataProvider?.data, let base = CFDataGetBytePtr(pixels),
          image.bytesPerRow >= image.width * 4, CFDataGetLength(pixels) >= image.bytesPerRow * image.height
    else { throw CocoaError(.fileReadCorruptFile) }

    let stride = 192 * 4
    var frame = Data(count: stride * 208)
    var sizes: [Int] = []
    var blocks = Data()
    try withExtendedLifetime(pixels) {
        for index in 0..<88 {
            let origin = base.advanced(by: (index / 8 * 208) * image.bytesPerRow + index % 8 * stride)
            frame.withUnsafeMutableBytes { destination in
                for y in 0..<208 {
                    memcpy(destination.baseAddress! + y * stride, origin + y * image.bytesPerRow, stride)
                }
            }
            let block = try (frame as NSData).compressed(using: .lz4) as Data
            sizes.append(block.count)
            blocks.append(block)
        }
    }
    let header = Header(id: manifest.id, bitmap: image.bitmapInfo.rawValue, profile: profile as Data,
                        intent: image.renderingIntent.rawValue, interpolate: image.shouldInterpolate, sizes: sizes)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let metadata = try encoder.encode(header)
    var file = withUnsafeBytes(of: UInt32(metadata.count).littleEndian) { Data($0) }
    file.append(metadata)
    file.append(blocks)
    try file.write(to: output, options: .atomic)
}

guard CommandLine.arguments.count == 3 else { throw CocoaError(.fileReadInvalidFileName) }
try pack(folder: URL(fileURLWithPath: CommandLine.arguments[1]), output: URL(fileURLWithPath: CommandLine.arguments[2]))
