// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Darwin
import DiskArbitration
import IOKit

/// Kept only in memory. Mount paths and device identities are not saved with results.
public struct DriveVolume: Identifiable, Sendable, Equatable {
    public let name: String
    public let mountPath: String
    public let fileSystem: String
    public let availableBytes: UInt64
    public let capacityBytes: UInt64
    public let connection: String
    let identity: DriveMountIdentity
    public var id: String { mountPath + ":" + identity.source }
}

struct DriveMountIdentity: Sendable, Equatable {
    let device: Int32
    let fsid0: Int32
    let fsid1: Int32
    let source: String
    let physicalMedia: Set<UInt64>

    func matches(_ information: statfs, device: Int32) -> Bool {
        self.device == device && fsid0 == information.f_fsid.val.0 && fsid1 == information.f_fsid.val.1
            && source == driveCString(information.f_mntfromname)
            && information.f_flags & UInt32(MNT_LOCAL) != 0
            && information.f_flags & UInt32(MNT_RDONLY) == 0
    }
}

public struct DriveTestError: Error, LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum DriveVolumes {
    public static func available() throws -> [DriveVolume] {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: [])
        else { throw DriveTestError("macOS could not enumerate mounted volumes.") }
        return urls.compactMap { try? inspect($0, session: session) }.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    static func validate(_ volume: DriveVolume, root: Int32) throws {
        try validatePinned(volume, root: root)
        guard let session = DASessionCreate(kCFAllocatorDefault) else {
            throw DriveTestError("The selected volume could not be revalidated.")
        }
        let current = try inspect(URL(fileURLWithPath: volume.mountPath), session: session)
        guard current.identity == volume.identity else {
            throw DriveTestError("The selected volume was replaced or remounted. Select it again.")
        }
    }

    static func validatePinned(_ volume: DriveVolume, root: Int32) throws {
        var information = statfs()
        var metadata = stat()
        guard fstatfs(root, &information) == 0, fstat(root, &metadata) == 0,
              volume.identity.matches(information, device: metadata.st_dev),
              driveCString(information.f_mntonname) == volume.mountPath else {
            throw DriveTestError("The selected volume was disconnected or its mount changed. Select it again.")
        }
    }

    private static func inspect(_ url: URL, session: DASession) throws -> DriveVolume {
        let path = url.standardizedFileURL.path
        let root = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { throw DriveTestError("The volume cannot be opened.") }
        defer { close(root) }
        var info = statfs()
        var metadata = stat()
        guard fstatfs(root, &info) == 0, fstat(root, &metadata) == 0,
              info.f_flags & UInt32(MNT_LOCAL) != 0, info.f_flags & UInt32(MNT_RDONLY) == 0,
              path != "/", driveCString(info.f_mntonname) == path,
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let description = DADiskCopyDescription(disk) as? [String: Any],
              (description[kDADiskDescriptionDeviceInternalKey as String] as? Bool) == false,
              (description[kDADiskDescriptionMediaWritableKey as String] as? Bool) == true,
              let bsd = DADiskGetBSDName(disk), "/dev/" + String(cString: bsd) == driveCString(info.f_mntfromname)
        else { throw DriveTestError("Choose a writable, local external physical volume.") }
        let media = DADiskCopyIOMedia(disk)
        guard media != 0 else { throw DriveTestError("The volume has no verified physical media.") }
        defer { IOObjectRelease(media) }
        let physical = try physicalMedia(from: media)
        let blockSize = UInt64(info.f_bsize)
        let name = (description[kDADiskDescriptionVolumeNameKey as String] as? String) ?? url.lastPathComponent
        return DriveVolume(name: name, mountPath: path, fileSystem: driveCString(info.f_fstypename),
            availableBytes: UInt64(info.f_bavail) * blockSize, capacityBytes: UInt64(info.f_blocks) * blockSize,
            connection: physical.protocols.sorted().joined(separator: "/"),
            identity: .init(device: metadata.st_dev, fsid0: info.f_fsid.val.0, fsid1: info.f_fsid.val.1,
                            source: driveCString(info.f_mntfromname), physicalMedia: physical.ids))
    }

    /// Walk every parent branch, including APFS containers, and require external
    /// physical storage evidence. Unknown, mixed, internal and virtual backing is rejected.
    private static func physicalMedia(from media: io_registry_entry_t) throws -> (ids: Set<UInt64>, protocols: Set<String>) {
        var visited = Set<UInt64>()
        var physical = Set<UInt64>()
        var protocols = Set<String>()
        var rejected = false
        func visit(_ entry: io_registry_entry_t, depth: Int) {
            guard depth < 64 else { rejected = true; return }
            var identifier: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &identifier) == KERN_SUCCESS else { rejected = true; return }
            guard visited.insert(identifier).inserted else { return }
            if let properties = IORegistryEntryCreateCFProperty(entry, "Protocol Characteristics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let transport = properties["Physical Interconnect"] as? String {
                let location = properties["Physical Interconnect Location"] as? String
                let physicalTypes: Set<String> = ["USB", "FireWire", "SATA", "SAS", "PCI", "PCI-Express", "Thunderbolt", "Secure Digital"]
                if location != "External" || !physicalTypes.contains(transport) { rejected = true }
                else { physical.insert(identifier); protocols.insert(transport) }
            }
            // Disk images must remain ineligible even when their backing file is on an external disk.
            if IOObjectConformsTo(entry, "IOHDIXController") != 0 || IOObjectConformsTo(entry, "IOHDIXHDDrive") != 0 {
                rejected = true
            }
            // Stop at storage device protocol evidence; upstream PCI controllers describe
            // the Mac's internal controller rather than the location of the attached media.
            if physical.contains(identifier) { return }
            var iterator: io_iterator_t = 0
            guard IORegistryEntryGetParentIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS,
                  iterator != IO_OBJECT_NULL else { rejected = true; return }
            defer { IOObjectRelease(iterator) }
            var foundParent = false
            while case let parent = IOIteratorNext(iterator), parent != 0 {
                foundParent = true
                visit(parent, depth: depth + 1)
                IOObjectRelease(parent)
            }
            if !foundParent || IOIteratorIsValid(iterator) == 0 { rejected = true }
        }
        visit(media, depth: 0)
        guard !rejected, !physical.isEmpty else {
            throw DriveTestError("macOS did not confirm exclusively external physical storage for this volume.")
        }
        return (physical, protocols)
    }
}

func driveCString<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in
        String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
    }
}
