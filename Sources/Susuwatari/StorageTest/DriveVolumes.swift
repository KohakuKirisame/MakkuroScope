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

    public func isSameMount(as other: DriveVolume) -> Bool {
        mountPath == other.mountPath && identity == other.identity
    }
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
        guard current.isSameMount(as: volume) else {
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
              let deviceInternal = description[kDADiskDescriptionDeviceInternalKey as String] as? Bool,
              (description[kDADiskDescriptionMediaWritableKey as String] as? Bool) == true,
              let bsd = DADiskGetBSDName(disk), "/dev/" + String(cString: bsd) == driveCString(info.f_mntfromname)
        else { throw DriveTestError("Choose a writable, local external physical volume.") }
        let media = DADiskCopyIOMedia(disk)
        guard media != 0 else { throw DriveTestError("The volume has no verified physical media.") }
        defer { IOObjectRelease(media) }
        let physical = try physicalMedia(from: media, deviceInternal: deviceInternal)
        let blockSize = UInt64(info.f_bsize)
        let name = (description[kDADiskDescriptionVolumeNameKey as String] as? String) ?? url.lastPathComponent
        return DriveVolume(name: name, mountPath: path, fileSystem: driveCString(info.f_fstypename),
            availableBytes: UInt64(info.f_bavail) * blockSize, capacityBytes: UInt64(info.f_blocks) * blockSize,
            connection: physical.protocols.sorted().joined(separator: "/"),
            identity: .init(device: metadata.st_dev, fsid0: info.f_fsid.val.0, fsid1: info.f_fsid.val.1,
                            source: driveCString(info.f_mntfromname), physicalMedia: physical.ids))
    }

    struct Backing {
        let transport: String
        let location: String?
        let nativeSD: Bool
        let removable: Bool?
        let writable: Bool?
    }

    static func eligible(_ devices: [Backing], deviceInternal: Bool) -> Bool {
        guard !devices.isEmpty else { return false }
        return devices.allSatisfy { device in
            guard device.writable == true else { return false }
            // Disk Arbitration can describe the built-in slot as internal. Only a
            // removable card on the native SD driver can qualify through that slot.
            if device.nativeSD {
                return devices.count == 1 && device.removable == true
                    && (device.transport == "Secure Digital" || device.transport == "SD")
                    && (device.location == "Internal" || device.location == "External")
            }
            guard !deviceInternal, device.location == "External" else { return false }
            switch device.transport {
            case "USB", "FireWire", "SATA", "SAS", "PCI", "PCI-Express", "Thunderbolt": return true
            case "Secure Digital": return device.removable == true
            default: return false
            }
        }
    }

    /// Walk all backing stores. Only a whole IOMedia directly below a storage
    /// driver identifies the physical medium. APFS containers can also report Whole.
    private static func physicalMedia(from media: io_registry_entry_t, deviceInternal: Bool) throws
        -> (ids: Set<UInt64>, protocols: Set<String>) {
        var visited = Set<UInt64>()
        var physical = Set<UInt64>()
        var devices = [Backing]()
        var rejected = false
        func visit(_ entry: io_registry_entry_t, depth: Int, child: io_registry_entry_t = 0,
                   whole: RegistryEntry? = nil) {
            guard depth < 64 else { rejected = true; return }
            var identifier: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &identifier) == KERN_SUCCESS else { rejected = true; return }
            guard visited.insert(identifier).inserted else { return }
            // Disk images must remain ineligible even when their backing file is on an external disk.
            if IOObjectConformsTo(entry, "IOHDIXController") != 0 || IOObjectConformsTo(entry, "IOHDIXHDDrive") != 0
                || IOObjectConformsTo(entry, "IODiskImageBlockStorageDeviceInKernel") != 0 {
                rejected = true; return
            }
            let properties = RegistryEntry(handle: entry).property("Protocol Characteristics") as? [String: Any]
            if let whole {
                guard let transport = properties?["Physical Interconnect"] as? String else { rejected = true; return }
                devices.append(Backing(transport: transport, location: properties?["Physical Interconnect Location"] as? String,
                                       nativeSD: IOObjectConformsTo(entry, "AppleSDXCBlockStorageDevice") != 0,
                                       removable: PortValue.bool(whole.property("Removable")),
                                       writable: PortValue.bool(whole.property("Writable"))))
                physical.insert(identifier)
                return
            }
            var medium: RegistryEntry?
            if IOObjectConformsTo(entry, "IOBlockStorageDriver") != 0 {
                let disk = RegistryEntry(handle: child)
                var mediaID: UInt64 = 0
                guard child != 0, IOObjectConformsTo(child, "IOMedia") != 0,
                      PortValue.bool(disk.property("Whole")) == true,
                      IORegistryEntryGetRegistryEntryID(child, &mediaID) == KERN_SUCCESS else { rejected = true; return }
                // A card replacement can reuse the same reader and BSD name.
                physical.insert(mediaID)
                medium = disk
            } else if properties?["Physical Interconnect"] != nil {
                rejected = true; return
            }
            var iterator: io_iterator_t = 0
            guard IORegistryEntryGetParentIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS,
                  iterator != IO_OBJECT_NULL else { rejected = true; return }
            defer { IOObjectRelease(iterator) }
            var foundParent = false
            while case let parent = IOIteratorNext(iterator), parent != 0 {
                foundParent = true
                visit(parent, depth: depth + 1, child: entry, whole: medium)
                IOObjectRelease(parent)
            }
            if !foundParent || IOIteratorIsValid(iterator) == 0 { rejected = true }
        }
        visit(media, depth: 0)
        guard !rejected, eligible(devices, deviceInternal: deviceInternal) else {
            throw DriveTestError("macOS did not confirm exclusively external physical storage for this volume.")
        }
        return (physical, Set(devices.map(\.transport)))
    }
}

func driveCString<T>(_ tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in
        String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
    }
}
