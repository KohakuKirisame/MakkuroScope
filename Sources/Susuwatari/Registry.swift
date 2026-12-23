// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import IOKit

/// A registry entry is borrowed only for the lifetime of the transform.
package struct RegistryEntry {
    package let handle: io_registry_entry_t

    package static func collect<T>(_ service: String, _ transform: (Self) -> T?) -> [T]? {
        guard let match = IOServiceMatching(service) else { return nil }
        var iterator: io_iterator_t = IO_OBJECT_NULL
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator)
        guard iterator != IO_OBJECT_NULL else { return status == KERN_SUCCESS ? [] : nil }
        defer { IOObjectRelease(iterator) }
        guard status == KERN_SUCCESS else { return nil }

        var rows: [T] = []
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(entry) }
            if let row = transform(Self(handle: entry)) { rows.append(row) }
        }
        // Discard a partial enumeration if the registry changed underneath it.
        return IOIteratorIsValid(iterator) != 0 ? rows : nil
    }

    package func property(_ key: String) -> AnyObject? {
        IORegistryEntryCreateCFProperty(handle, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
    }

    package func integer<T: FixedWidthInteger>(_ key: String) -> T? {
        guard let value = property(key), CFGetTypeID(value) == CFNumberGetTypeID(),
              let number = value as? NSNumber,
              let integer = Int64(exactly: number) else { return nil }
        return T(exactly: integer)
    }
}
