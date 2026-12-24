// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation
import ImageIO
import Kotodama
import Testing
import UniformTypeIdentifiers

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
        #expect(try PetPackage(from: copy).hasDirections)
        let json = try String(contentsOf: copy.appending(path: "pet.json"), encoding: .utf8)
        #expect(!json.contains("private"))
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
