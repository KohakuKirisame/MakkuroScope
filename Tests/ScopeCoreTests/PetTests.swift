// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation
import ImageIO
@testable import Kotodama
import Testing
import UniformTypeIdentifiers

@Test func petSelectionPreservesInstalledCopiesAndBuiltInChoices() {
    let id = UUID()
    #expect(PetSelection(storedValue: nil) == .makkuro)
    #expect(PetSelection(storedValue: "unknown") == .makkuro)
    #expect(PetSelection.makkuro.storedValue == nil)
    #expect(PetSelection(storedValue: id.uuidString) == .imported(id))
    #expect(PetSelection.imported(id).storedValue == id.uuidString)
    for pet in BuiltInPet.allCases {
        let choice = PetSelection.builtIn(pet)
        #expect(PetSelection(storedValue: choice.storedValue) == choice)
    }
}

private func renderedPixels(_ frame: CGImage) throws -> Data {
    try #require(frame.width == 192 && frame.height == 208)
    var pixels = Data(count: 192 * 208 * 4)
    try pixels.withUnsafeMutableBytes { bytes in
        let context = try #require(CGContext(data: bytes.baseAddress, width: 192, height: 208, bitsPerComponent: 8,
                                             bytesPerRow: 192 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(frame, in: CGRect(x: 0, y: 0, width: 192, height: 208))
    }
    return pixels
}

@Test func allBuiltInsMatchTheirOriginalPackagesFrameForFrame() throws {
    let pets = BuiltInPet.allCases
    let chinese = Catalog(language: .simplified)
    #expect(pets.map { chinese.text($0.title) } == ["小煤球", "雾雨魔理沙", "泡狐龙", "法仆塔"])
    for language in AppLanguage.allCases {
        let catalog = Catalog(language: language)
        #expect(Set(pets.compactMap { catalog.strings[$0.title] }).count == pets.count)
    }
    for pet in pets {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appending(path: "Sources/Kotodama/Pets").appending(path: pet.id)
        let manifest = try Data(contentsOf: url.appending(path: "pet.json"))
        let json = try #require(JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        #expect(json["id"] as? String == pet.id)
        #expect(json["spriteVersionNumber"] as? Int == 2)
        let package = try PetPackage(from: url)
        #expect(package.name == pet.title && package.hasDirections)
        let sprite = try PetSprite(builtIn: pet)
        #expect(sprite.name == package.name && sprite.hasDirections)
        #expect(sprite.frame(-1) == nil && sprite.frame(88) == nil)
        let thumb = try PetPackage.thumbnail(from: url)
        #expect(thumb.width == 192 && thumb.height == 208)
        let image = package.image
        let ctx = try #require(CGContext(data: nil, width: 1536, height: 2288, bitsPerComponent: 8,
                                         bytesPerRow: 1536 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1536, height: 2288))
        let alpha = try #require(ctx.data?.assumingMemoryBound(to: UInt8.self))
        for index in 0..<88 {
            try autoreleasepool {
                let expected = try renderedPixels(#require(package.frame(index)))
                let actual = try renderedPixels(#require(sprite.frame(index)))
                #expect(actual.elementsEqual(expected), "Changed pixels in \(pet.id)/\(index)")
            }
            let row = index / 8, column = index % 8
            let count = row < 9 ? PetMotion.allCases[row].milliseconds.count : 8
            let required = column < count || index == 6
            var visible = 0
            var touchesEdge = false
            for y in 0..<208 {
                let start = (208 * row + y) * 1536 + column * 192
                for x in 0..<192 where alpha[(start + x) * 4 + 3] > 0 {
                    visible += 1
                    if x == 0 || x == 191 || y == 0 || y == 207 { touchesEdge = true }
                }
            }
            #expect(required ? visible > 1_000 : visible == 0, "Invalid cell \(pet.id)/\(index)")
            #expect(!touchesEdge, "Frame touches its neighbor in \(pet.id)/\(index)")
        }
    }
}

@Test func packedPetRejectsInvalidIndexAndTruncatedBlocks() throws {
    try withPetFolder { _, folder in
        let source = BuiltInPet.makkuro
        let url = folder.appending(path: "sample.lz4")
        let data = try Data(contentsOf: source.atlasURL)
        #expect(throws: PetError.sheet) { try PackedPetAtlas(url: source.atlasURL, id: "another-pet") }
        for invalid in [Data(), Data([255, 255, 255, 255]), Data(data.dropLast()), data + Data([0])] {
            try invalid.write(to: url, options: .atomic)
            #expect(throws: PetError.sheet) { try PackedPetAtlas(url: url, id: source.id) }
        }
        var damaged = data
        let headerSize = data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        damaged[4 + headerSize] ^= 0xff
        try damaged.write(to: url, options: .atomic)
        let atlas = try PackedPetAtlas(url: url, id: source.id)
        #expect(atlas.frame(0) == nil)
        #expect(atlas.frame(1) != nil)
        #expect(throws: PetError.package) { try PetPackage(from: url) }
    }
}

@Test func damagedLibraryCopiesCanStillBeManagedWithoutListingThemAsImportSources() throws {
    try withPetFolder { root, _ in
        let copy = root.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: false)
        try Data("broken".utf8).write(to: copy.appending(path: "pet.json"))
        #expect(PetPackage.discover(in: root).isEmpty)
        #expect(PetPackage.discover(in: root, includingDamaged: true).map(\.name) == [copy.lastPathComponent])
        #expect(throws: PetError.package) { try PetPackage.thumbnail(from: copy) }
    }
}

private func withPetFolder(_ test: (URL, URL) throws -> Void) throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let folder = root.appending(path: "test-pet")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try test(root, folder)
}

// No user artwork, paths or captures in fixtures. Encode an empty raster of known geometry.
private func writeSheet(to url: URL, rows: Int) throws {
    let context = try #require(CGContext(data: nil, width: 1536, height: rows * 208, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let target = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(target, try #require(context.makeImage()), nil)
    #expect(CGImageDestinationFinalize(target))
}

@Test func petImportsBothAtlasesAndKeepsOnlyTheLocalCopy() throws {
    try withPetFolder { root, folder in
        let image = folder.appending(path: "spritesheet.png")
        let manifest = folder.appending(path: "pet.json")
        try writeSheet(to: image, rows: 9)
        try Data(#"{"name":"Sample","slug":"sample"}"#.utf8).write(to: manifest)
        let v1 = try PetPackage(from: manifest)
        #expect(v1.name == "Sample")
        #expect(!v1.hasDirections)
        let legacy = PetSprite(imported: v1)
        #expect(!legacy.hasDirections && legacy.name == "Sample")
        #expect(legacy.frame(71) != nil && legacy.frame(72) == nil)
        #expect(v1.frame(71)?.width == 192)
        #expect(v1.frame(71)?.height == 208)
        #expect(v1.frame(72) == nil)
        #expect(v1.frame(-1) == nil)
        #expect(try PetPackage(from: image).name == "spritesheet")
        try Data(#"{"displayName":"Test","spriteVersionNumber":2,"spritesheetPath":"spritesheet.png","extra":"private"}"#.utf8)
            .write(to: manifest)
        #expect(throws: PetError.sheet) { try PetPackage(from: folder) }
        try writeSheet(to: image, rows: 11)
        let v2 = try PetPackage(from: folder)
        #expect(v2.hasDirections)
        #expect(v2.frame(87)?.height == 208)
        #expect(v2.frame(88) == nil)
        let library = root.appending(path: "library")
        let id = try v2.install(in: library)
        try FileManager.default.removeItem(at: folder)
        let copy = library.appending(path: id.uuidString)
        #expect(PetPackage.discover(in: library).map(\.name) == ["Test"])
        let restored = PetSprite(imported: try PetPackage(from: copy))
        #expect(restored.hasDirections && restored.name == "Test")
        for motion in PetMotion.allCases {
            for offset in motion.milliseconds.indices {
                let index = motion.rawValue * 8 + offset
                #expect(legacy.frame(index) != nil && restored.frame(index) != nil)
            }
        }
        for index in 72..<88 { #expect(restored.frame(index) != nil) }
        let json = try String(contentsOf: copy.appending(path: "pet.json"), encoding: .utf8)
        #expect(!json.contains("private"))
        let installed = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(installed["id"] as? String == id.uuidString.lowercased())
        #expect(installed["spriteVersionNumber"] as? Int == 2)
    }
}

@Test func petImportsWebPAndRetainsTheOriginalSheet() throws {
    try withPetFolder { root, folder in
        // A synthetic, transparent 1536 × 2288 lossless WebP. ImageIO on
        // macOS can read WebP without providing an encoder for test fixtures.
        let bytes = try #require(Data(base64Encoded: """
        UklGRrQAAABXRUJQVlA4TKgAAAAv/8U7EgcQEREQkCT93x8Y0f+M//znP//5z3/+85///Oc///nPf/7zn//8
        5z//+c9//vOf//znP//5z3/+85///Oc///nPf/7zn//85z//+c9//vOf//znP//5z3/+85///Oc///nPf/7z
        n//85z//+c9//vOf//znP//5z3/+85///Oc///nPf/7zn//85z//+c9//vOf//znP//5z3/+85///Of/aQA=
        """, options: .ignoreUnknownCharacters))
        let file = folder.appending(path: "gaze.webp")
        try bytes.write(to: file)
        let package = try PetPackage(from: file)
        let id = try package.install(in: root)
        let copy = root.appending(path: id.uuidString)
        #expect(try Data(contentsOf: copy.appending(path: "spritesheet.webp")) == bytes)
        let restored = PetSprite(imported: try PetPackage(from: copy))
        #expect(restored.name == "gaze" && restored.hasDirections)
        #expect(restored.frame(87)?.width == 192)
        #expect(try PetPackage.thumbnail(from: copy).height == 208)
    }
}

@Test func petRejectsInvalidFilesAndUnsafeReferences() throws {
    try withPetFolder { root, folder in
        let manifest = folder.appending(path: "pet.json")
        let image = root.appending(path: "sheet.png")
        try writeSheet(to: image, rows: 9)
        for reference in ["../sheet.png", "https://example.invalid/sheet.png", "/sheet.png", "a\\sheet.png"] {
            try JSONEncoder().encode(["spritesheetPath": reference]).write(to: manifest)
            #expect(throws: PetError.package) { try PetPackage(from: folder) }
        }
        let link = folder.appending(path: "spritesheet.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: image)
        try Data("{}".utf8).write(to: manifest)
        #expect(throws: PetError.package) { try PetPackage(from: folder) }
        try Data(repeating: 0, count: 65_537).write(to: manifest)
        #expect(throws: PetError.size) { try PetPackage(from: folder) }
        try writeSheet(to: image, rows: 10)
        #expect(throws: PetError.sheet) { try PetPackage(from: image) }
        try Data("unreadable".utf8).write(to: image)
        #expect(throws: PetError.sheet) { try PetPackage(from: image) }
    }
}

@Test func petReadsStoredAndCompressedZipWithoutExtracting() throws {
    try withPetFolder { root, folder in
        try writeSheet(to: folder.appending(path: "spritesheet.png"), rows: 9)
        try Data(#"{"name":"Test","spritesheetPath":"spritesheet.png"}"#.utf8)
            .write(to: folder.appending(path: "pet.json"))
        for (index, level) in ["-0", "-9"].enumerated() {
            let zip = root.appending(path: "package-\(index).zip")
            let process = Process()
            process.currentDirectoryURL = index == 0 ? folder : root
            process.executableURL = URL(filePath: "/usr/bin/zip")
            process.arguments = ["-q", level, "-r", zip.path] + (index == 0 ? ["pet.json", "spritesheet.png"] : ["test-pet"])
            try process.run()
            process.waitUntilExit()
            try #require(process.terminationStatus == 0)
            let package = try PetPackage(from: zip)
            #expect(package.name == "Test")
            for ext in ["pet", "petdex"] {
                let archive = root.appending(path: "copy-\(index).\(ext)")
                try FileManager.default.copyItem(at: zip, to: archive)
                let imported = PetSprite(imported: try PetPackage(from: archive))
                #expect(imported.name == "Test" && imported.frame(0) != nil)
            }
            var broken = try Data(contentsOf: zip)
            let directory = try #require(broken.range(of: Data([0x50, 0x4b, 0x01, 0x02]), options: .backwards))
            broken[directory.lowerBound + 16] ^= 0x01
            try broken.write(to: zip)
            #expect(throws: PetError.package) { try PetPackage(from: zip) }
            try broken.prefix(21).write(to: zip)
            #expect(throws: PetError.package) { try PetPackage(from: zip) }
        }
    }
}

@Test func petMotionSkipsPaddingAndTracksThePointerClockwise() {
    #expect(PetMotion.allCases.map { $0.milliseconds.count } == [6, 8, 8, 4, 5, 8, 6, 6, 6])
    #expect(PetMotion(mood: .busy) == .running)
    #expect(PetMotion(mood: .diagnostic) == .review)
    #expect(PetMotion(mood: .hot) == .failed)
    #expect(PetMotion.gaze(dx: 0, dy: 1) == 72)
    #expect(PetMotion.gaze(dx: 1, dy: 0) == 76)
    #expect(PetMotion.gaze(dx: 0, dy: -1) == 80)
    #expect(PetMotion.gaze(dx: -1, dy: 0) == 84)
}

@Test func selectedPetUsesStatusMotionsWithoutDesktopGestures() {
    let expected: [CompanionMood: PetMotion] = [
        .scout: .idle, .charging: .idle, .rest: .waiting, .lowBattery: .waiting,
        .hot: .failed, .inspect: .review, .diagnostic: .review,
        .driveTest: .running, .recording: .running, .busy: .running
    ]
    for mood in CompanionMood.allCases {
        #expect(PetMotion(mood: mood) == expected[mood])
    }
    func experiment(_ thermal: String?) -> CompanionMood {
        .resolve(thermal: thermal, testing: false, recording: false, charging: nil,
                 battery: nil, cpu: 8, inspecting: true, diagnostic: false, active: true,
                 dark: false, experimenting: true)
    }
    #expect(experiment(nil) == .busy)
    #expect(experiment("Serious") == .hot)
    for language in AppLanguage.allCases {
        let catalog = Catalog(language: language)
        #expect(catalog.text("Meet {0}", ["Local {pet}"]).contains("Local {pet}"))
        #expect(catalog.strings["Open at login"] != nil)
    }
}
