// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The app keeps a single, orientation-corrected local raster without source
/// metadata. It never retains a bookmark to the user's original file.
public enum Wallpaper {
    public static let types: [UTType] = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif", "hiec",
                                        "avif", "av1", "webp"].compactMap { UTType(filenameExtension: $0) }
    static let invalid = CocoaError(.fileReadCorruptFile)

    public static func load(_ url: URL, saveTo destination: URL? = nil) throws -> CGImage {
        guard url.isFileURL, let file = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              file.isRegularFile == true, let size = file.fileSize,
              (1...64_000_000).contains(size) else { throw invalid }
        var bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard bytes.count == size else { throw invalid }
        if url.pathExtension.lowercased() == "av1", !bytes.dropFirst(4).starts(with: "ftyp".utf8) {
            bytes = try AV1Still.container(bytes)
        }
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(bytes as CFData, options as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              ["public.jpeg", "public.png", "public.tiff", "public.heic", "public.heif", "public.heics",
               "public.avif", "org.webmproject.webp"].contains(type),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, options as CFDictionary) as? [CFString: Any],
              let w = metadata[kCGImagePropertyPixelWidth] as? Int, let h = metadata[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 100_000_000 / h else { throw invalid }
        let thumbnail: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true,
                                         kCGImageSourceThumbnailMaxPixelSize: min(4096, max(w, h))]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnail as CFDictionary) else { throw invalid }
        if let destination {
            let buffer = NSMutableData()
            guard let sink = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil) else { throw invalid }
            CGImageDestinationAddImage(sink, image, nil)
            guard CGImageDestinationFinalize(sink), buffer.length <= 64_000_000 else { throw invalid }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (buffer as Data).write(to: destination, options: .atomic)
        }
        return image
    }
}
