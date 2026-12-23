// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation
import IOKit

/// Private baseline identity. Interface names never leave the sampler or enter encoded reports.
struct SystemNetworkKey: Hashable {
    let name: String
    let changedSeconds: Int64
    let changedMicroseconds: Int64
}

enum SystemIOReader {
    static func capacity() -> (total: UInt64, free: UInt64)? {
        var value = statfs()
        guard statfs("/", &value) == 0, value.f_bsize > 0,
              let total = SystemMemoryReader.bytes(pages: value.f_blocks, pageSize: UInt64(value.f_bsize)),
              let free = SystemMemoryReader.bytes(pages: value.f_bavail, pageSize: UInt64(value.f_bsize)),
              free <= total else { return nil }
        return (total, free)
    }

    static func isIncludedNetwork(name: String, type: UInt8) -> Bool {
        // enN is the BSD namespace for Ethernet and infrastructure Wi-Fi links.
        // Filtering the namespace also excludes Ethernet-like VM and peer-to-peer interfaces.
        guard type == UInt8(IFT_ETHER), name.hasPrefix("en") else { return false }
        let suffix = name.dropFirst(2)
        return !suffix.isEmpty && suffix.utf8.allSatisfy { (48...57).contains($0) }
    }

    static func network() -> [SystemNetworkKey: SystemByteCounters]? {
        // IFMIB exports the kernel's 64-bit counters directly, once per interface.
        // Address enumeration can repeat an interface and is deliberately not used.
        var mib: [Int32] = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFALLDATA, 0, IFDATA_GENERAL]
        var size = 0
        guard sysctl(&mib, u_int(mib.count), nil, &size, nil, 0) == 0,
              size > 0, size % MemoryLayout<ifmibdata>.stride == 0 else { return nil }
        var interfaces = [ifmibdata](repeating: ifmibdata(), count: size / MemoryLayout<ifmibdata>.stride)
        let allocated = size
        let status = interfaces.withUnsafeMutableBytes { buffer in
            sysctl(&mib, u_int(mib.count), buffer.baseAddress, &size, nil, 0)
        }
        guard status == 0, size <= allocated, size % MemoryLayout<ifmibdata>.stride == 0 else { return nil }
        var result: [SystemNetworkKey: SystemByteCounters] = [:]
        for var interface in interfaces.prefix(size / MemoryLayout<ifmibdata>.stride) {
            let name = withUnsafeBytes(of: &interface.ifmd_name) { buffer in
                String(bytes: buffer.prefix { $0 != 0 }, encoding: .utf8)
            }
            guard let name, isIncludedNetwork(name: name, type: interface.ifmd_data.ifi_type) else { continue }
            let changed = interface.ifmd_data.ifi_lastchange
            let key = SystemNetworkKey(name: name, changedSeconds: Int64(changed.tv_sec), changedMicroseconds: Int64(changed.tv_usec))
            guard result[key] == nil else { return nil }
            result[key] = SystemByteCounters(first: interface.ifmd_data.ifi_ibytes, second: interface.ifmd_data.ifi_obytes)
        }
        return result.isEmpty ? nil : result
    }

    private enum DiskReading {
        case excluded
        case unavailable
        case counters(UInt64, SystemByteCounters)
    }

    static func disks() -> [UInt64: SystemByteCounters]? {
        guard let readings = RegistryEntry.collect("IOBlockStorageDriver", { entry -> DiskReading? in
            // Count the lowest storage driver once when another driver is layered above it.
            if hasStorageDriverAncestor(entry.handle) { return .excluded }
            let options = IOOptionBits(kIORegistryIterateParents | kIORegistryIterateRecursively)
            guard let property = IORegistryEntrySearchCFProperty(
                entry.handle, kIOServicePlane, "Protocol Characteristics" as CFString, kCFAllocatorDefault, options
            ), let characteristics = property as? [String: Any] else { return .unavailable }
            if characteristics["Physical Interconnect"] as? String == "Virtual Interface" { return .excluded }
            guard let location = characteristics["Physical Interconnect Location"] as? String else { return .unavailable }
            switch location {
            case "File", "RAM": return .excluded
            case "Internal", "External", "Internal/External": break
            default: return .unavailable
            }
            guard let statistics = entry.property("Statistics") as? [String: Any],
                  let read = unsignedCounter(statistics["Bytes (Read)"]),
                  let written = unsignedCounter(statistics["Bytes (Write)"]) else { return .unavailable }
            var identity: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry.handle, &identity) == KERN_SUCCESS else { return .unavailable }
            return .counters(identity, SystemByteCounters(first: read, second: written))
        }) else { return nil }
        var result: [UInt64: SystemByteCounters] = [:]
        for reading in readings {
            switch reading {
            case .excluded: continue
            case .unavailable: return nil
            case let .counters(identity, counters):
                guard result[identity] == nil else { return nil }
                result[identity] = counters
            }
        }
        return result.isEmpty ? nil : result
    }

    private static func hasStorageDriverAncestor(_ entry: io_registry_entry_t) -> Bool {
        var cursor = entry
        var ownsCursor = false
        defer { if ownsCursor { IOObjectRelease(cursor) } }
        while true {
            var parent: io_registry_entry_t = IO_OBJECT_NULL
            guard IORegistryEntryGetParentEntry(cursor, kIOServicePlane, &parent) == KERN_SUCCESS,
                  parent != IO_OBJECT_NULL else { return false }
            if ownsCursor { IOObjectRelease(cursor) }
            cursor = parent
            ownsCursor = true
            if IOObjectConformsTo(cursor, "IOBlockStorageDriver") != 0 { return true }
        }
    }

    static func unsignedCounter(_ value: Any?) -> UInt64? {
        guard let value = value as AnyObject?, CFGetTypeID(value) == CFNumberGetTypeID(),
              let number = value as? NSNumber else { return nil }
        return UInt64(exactly: number)
    }
}
