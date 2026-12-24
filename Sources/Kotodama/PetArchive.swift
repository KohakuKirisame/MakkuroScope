// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import zlib

/// Read two selected entries in memory. Archive paths are never used as filesystem paths.
/// A pet fits in classic ZIP. Reject split, encrypted, ZIP64 and ambiguous packages.
struct PetArchive {
    private struct Entry {
        let offset: Int
        let method: Int
        let compressed: Int
        let size: Int
        let checksum: UInt32
    }

    private let data: Data
    private let directory: Int
    private let entries: [String: Entry]
    private let prefix: String

    init(data: Data) throws {
        self.data = data
        guard data.count >= 22,
              let end = stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1).first(where: {
                  data.word($0) == 0x06054b50 && $0 + 22 + data.short($0 + 20) == data.count
              }), data.word(end + 4) == 0 else { throw PetError.package }
        let count = data.short(end + 10)
        directory = data.word(end + 16)
        guard (2...64).contains(count), data.short(end + 8) == count,
              directory + data.word(end + 12) == end else { throw PetError.package }
        var offset = directory
        var entries = [String: Entry]()
        for _ in 0..<count {
            guard offset + 46 <= end, data.word(offset) == 0x02014b50,
                  data.short(offset + 8) & 1 == 0, data.short(offset + 34) == 0,
                  data.short(offset + 40) & 0xf000 != 0xa000 else { throw PetError.package }
            let start = offset + 46
            let stop = start + data.short(offset + 28)
            guard stop <= end, stop - start <= 1024,
                  let path = String(data: data[start..<stop], encoding: .utf8),
                  !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"),
                  !path.split(separator: "/").contains(".."), entries[path] == nil else { throw PetError.package }
            entries[path] = Entry(offset: data.word(offset + 42), method: data.short(offset + 10),
                                  compressed: data.word(offset + 20), size: data.word(offset + 24),
                                  checksum: UInt32(data.word(offset + 16)))
            offset = stop + data.short(offset + 30) + data.short(offset + 32)
        }
        let manifests = entries.keys.filter {
            !$0.hasPrefix("__MACOSX/") && $0.split(separator: "/").last == "pet.json" && !$0.hasSuffix("/")
        }
        guard offset == end, manifests.count == 1, let manifest = manifests.first else { throw PetError.package }
        prefix = String(manifest.dropLast("pet.json".count))
        self.entries = entries
    }

    func read(_ name: String, limit: Int) throws -> Data? {
        let path = prefix + name
        guard let entry = entries[path] else { return nil }
        guard entry.size > 0, entry.size <= limit else { throw PetError.size }
        let offset = entry.offset
        guard offset + 30 <= directory, data.word(offset) == 0x04034b50,
              data.short(offset + 6) & 1 == 0, data.short(offset + 8) == entry.method else { throw PetError.package }
        let nameEnd = offset + 30 + data.short(offset + 26)
        let start = nameEnd + data.short(offset + 28)
        let end = start + entry.compressed
        guard end <= directory, data[(offset + 30)..<nameEnd].elementsEqual(path.utf8) else { throw PetError.package }
        let bytes: Data
        switch entry.method {
        case 0 where entry.compressed == entry.size:
            bytes = data.subdata(in: start..<end)
        case 8:
            bytes = try inflateEntry(data[start..<end], size: entry.size)
        default:
            throw PetError.package
        }
        let crc = bytes.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
        guard crc == entry.checksum else { throw PetError.package }
        return bytes
    }

    private func inflateEntry(_ input: Data, size: Int) throws -> Data {
        // One extra byte detects a forged uncompressed size without expanding beyond the budget.
        var output = Data(count: size + 1)
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
        else { throw PetError.package }
        defer { inflateEnd(&stream) }
        let status = output.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(source.count)
                stream.next_out = destination.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(destination.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == size, stream.total_in == input.count
        else { throw PetError.package }
        output.removeLast()
        return output
    }
}

private extension Data {
    // Called only within fully bounded ZIP headers.
    func short(_ index: Int) -> Int {
        withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: index, as: UInt16.self))) }
    }

    func word(_ index: Int) -> Int {
        withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: index, as: UInt32.self))) }
    }
}
