// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum PetError: Error, Equatable {
    case package, size, sheet, storage
}

/// Codex and Petdex share a 192 × 208 cell grid. Only vetted pixels and a display
/// name survive import. Never execute hooks or resolve external manifest URLs.
public struct PetPackage: Sendable {
    public let name: String
    public let image: CGImage
    public var hasDirections: Bool { image.height == 2288 }
    private let bytes: Data
    private let filename: String

    private struct Manifest: Codable {
        var id: String?
        var displayName: String?
        var description: String?
        var name: String?
        var slug: String?
        var spritesheetPath: String?
        var spriteVersionNumber: Int?
    }

    private static let sheetLimit = 20 * 1024 * 1024
    private static let manifestLimit = 64 * 1024

    public init(from url: URL) throws {
        guard url.isFileURL else { throw PetError.package }
        let source = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard source.isSymbolicLink != true else { throw PetError.package }
        let manifest: Manifest
        let sheet: Data
        if source.isDirectory == true || url.lastPathComponent == "pet.json" {
            let folder = source.isDirectory == true ? url : url.deletingLastPathComponent()
            (manifest, sheet) = try Self.package { try Self.read(folder.appendingPathComponent($0), limit: $1) }
        } else if ["zip", "pet", "petdex"].contains(url.pathExtension.lowercased()) {
            guard let data = try Self.read(url, limit: 24 * 1024 * 1024) else { throw PetError.package }
            let archive = try PetArchive(data: data)
            (manifest, sheet) = try Self.package(archive.read)
        } else {
            guard ["webp", "png"].contains(url.pathExtension.lowercased()),
                  let data = try Self.read(url, limit: Self.sheetLimit) else { throw PetError.package }
            sheet = data
            manifest = Manifest(displayName: url.deletingPathExtension().lastPathComponent)
        }
        let name = manifest.displayName ?? manifest.name ?? manifest.slug ?? url.deletingPathExtension().lastPathComponent
        self.name = Self.title(name)
        guard let source = CGImageSourceCreateWithData(sheet as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.webP.identifier].contains(type),
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              info[kCGImagePropertyPixelWidth as String] as? Int == 1536,
              let height = info[kCGImagePropertyPixelHeight as String] as? Int,
              height == 1872 || height == 2288,
              manifest.spriteVersionNumber.map({ $0 == (height == 1872 ? 1 : 2) }) ?? true,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              image.width == 1536, image.height == height,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { throw PetError.sheet }
        self.image = image
        self.bytes = sheet
        self.filename = type == UTType.png.identifier ? "spritesheet.png" : "spritesheet.webp"
    }

    private static func package(_ load: (String, Int) throws -> Data?) throws -> (Manifest, Data) {
        guard let data = try load("pet.json", manifestLimit),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data) else { throw PetError.package }
        let names = manifest.spritesheetPath.map { [$0] } ?? ["spritesheet.webp", "spritesheet.png"]
        for path in names {
            let name = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
            guard !name.hasPrefix("."), name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:\0")) == nil,
                  name.utf8.count <= 255, ["webp", "png"].contains((name as NSString).pathExtension.lowercased())
            else { throw PetError.package }
            if let sheet = try load(name, sheetLimit) { return (manifest, sheet) }
        }
        throw PetError.package
    }

    private static func read(_ url: URL, limit: Int) throws -> Data? {
        // Check the open descriptor, not an earlier stat. A manifest cannot redirect
        // reads through a symlink, or block the importer with a named pipe.
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw PetError.package
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var status = stat()
        guard fstat(fd, &status) == 0, status.st_mode & S_IFMT == S_IFREG else { throw PetError.package }
        guard status.st_size > 0, status.st_size <= limit else { throw PetError.size }
        guard let data = try file.read(upToCount: limit + 1), data.count == status.st_size else { throw PetError.package }
        return data
    }

    private static func title(_ text: String) -> String {
        let cleaned = text.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Pet" : String(cleaned.prefix(64))
    }

    /// List available choices without loading any sprite images.
    public static func discover(in folder: URL, includingDamaged: Bool = false) -> [(url: URL, name: String)] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                     options: [.skipsHiddenFiles]) else { return [] }
        return urls.compactMap { url -> (url: URL, name: String)? in
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isDirectory == true, values.isSymbolicLink != true else { return nil }
            guard let data = try? read(url.appendingPathComponent("pet.json"), limit: manifestLimit),
                  let info = try? JSONDecoder().decode(Manifest.self, from: data) else {
                guard includingDamaged, UUID(uuidString: url.lastPathComponent) != nil else { return nil }
                return (url, url.lastPathComponent)
            }
            return (url, title(info.displayName ?? info.name ?? info.slug ?? url.lastPathComponent))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Render the first idle frame into its own buffer. A cropped CGImage alone
    /// can keep the entire 13 MiB source atlas alive for each visible tile.
    public static func thumbnail(from url: URL) throws -> CGImage {
        try autoreleasepool {
            let package = try PetPackage(from: url)
            guard let first = package.frame(0),
                  let context = CGContext(data: nil, width: first.width, height: first.height,
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw PetError.sheet }
            context.draw(first, in: CGRect(x: 0, y: 0, width: first.width, height: first.height))
            guard let copy = context.makeImage() else { throw PetError.sheet }
            return copy
        }
    }

    public func install(in library: URL) throws -> UUID {
        let id = UUID()
        let folder = library.appending(path: id.uuidString, directoryHint: .isDirectory)
        let manifest = Manifest(id: id.uuidString.lowercased(), displayName: name, description: "",
                                spritesheetPath: filename, spriteVersionNumber: hasDirections ? 2 : 1)
        let files = FileManager.default
        do {
            try files.createDirectory(at: library, withIntermediateDirectories: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            do {
                try bytes.write(to: folder.appending(path: filename), options: .atomic)
                try JSONEncoder().encode(manifest).write(to: folder.appending(path: "pet.json"), options: .atomic)
            } catch {
                try? files.removeItem(at: folder)
                throw error
            }
        } catch { throw PetError.storage }
        return id
    }
}
