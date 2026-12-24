// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import IOKit

/// A hub can gain a child while the upstream cable stays in the same port.
/// Entry and screen identifiers are session-local and never serialized.
package struct InventoryMembership: Equatable {
    private let devices: [UInt64]
    private let displays: [Display]

    private struct Display: Equatable {
        let id: CGDirectDisplayID
        let mode: Int32?
    }

    package static func current() -> Self? {
        var devices: [UInt64] = []
        for name in ["IOUSBHostDevice", "IOBlockStorageDriver", "IOThunderboltSwitch", "IOMedia", "IOEthernetInterface"] {
            guard let handles: [UInt64] = RegistryEntry.collect(name, { entry -> UInt64? in
                var id: UInt64 = 0
                return IORegistryEntryGetRegistryEntryID(entry.handle, &id) == KERN_SUCCESS ? id : nil
            }) else { return nil }
            devices.append(contentsOf: handles)
        }
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        if count > 0, CGGetOnlineDisplayList(count, &ids, &count) != .success { return nil }
        let displays = ids.prefix(Int(count)).sorted().map {
            Display(id: $0, mode: CGDisplayCopyDisplayMode($0)?.ioDisplayModeID)
        }
        return Self(devices: devices.sorted(), displays: displays)
    }
}
