// SPDX-License-Identifier: AGPL-3.0-only
import DiskArbitration
import Foundation
import IOKit

enum SDCardCollector {
    struct Media {
        let driverID: UInt64?
        let entryID: UInt64?
        let capacityBytes: UInt64?
        let preferredBlockSizeBytes: UInt64?
        let writable: Bool?
        let fileSystems: [String]?
    }

    static func capture(previous: [Port]? = nil) -> [Port]? {
        let slots = RegistryEntry.collect("AppleSDXCSlot") { readSlot($0, previous: previous) }
        return slots.map { rows in
            Dictionary(grouping: rows, by: \.number).compactMap { _, group in
                group.count == 1 ? group.first : nil
            }.sorted { $0.number < $1.number }
        }
    }

    private static func number(_ slot: [String: Any]) -> Int? {
        guard PortValue.bool(slot["BuiltIn"]) == true else { return nil }
        return PortValue.int(slot["PortNumber"] ?? slot["Slot"])
    }

    private static func readSlot(_ slot: RegistryEntry, previous: [Port]?) -> Port? {
        var properties: [String: Any] = [:]
        for key in ["BuiltIn", "PortNumber", "Slot", "Card Present", "ConnectionCount", "TransportsActive",
                    "Host Supports UHS-II", "Bus Voltage", "AuthorizationPending"] {
            properties[key] = slot.property(key)
        }
        guard let number = number(properties) else { return nil }
        guard PortValue.bool(properties["Card Present"]) == true else { return decode(slot: properties) }

        // Project only non-identifying fields. The original dictionary never leaves the slot.
        if let source = slot.property("Card Characteristics") as? NSDictionary {
            for key in ["Card Type", "Specification Version", "Speed Class", "UHS-II Supported",
                        "UHS-II Mode Enabled", "Write Protect Enabled", "CSD Protect Enabled", "Block Count"] {
                properties[key] = source[key]
            }
        }
        let transport: [String: Any]? = child(of: slot, matching: "IOPortTransportStateSD") { entry in
            var state: [String: Any] = [:]
            for key in ["Active", "TRM_TransportRestricted", "Speed Class Description",
                        "Card Type Description", "Specification Version Description"] {
                state[key] = entry.property(key)
            }
            return state
        }
        let media: Media? = child(of: slot, matching: "AppleSDXCBlockStorageDevice") { device in
            child(of: device, matching: "IOBlockStorageDriver") { driver in
                child(of: driver, matching: "IOMedia") { disk in
                    guard PortValue.bool(disk.property("Whole")) == true else { return nil }
                    let driverID = registryID(driver), entryID = registryID(disk)
                    let cached = previousFileSystems(previous, number: number, driverID: driverID, entryID: entryID)
                    return Media(driverID: driverID, entryID: entryID,
                                 capacityBytes: disk.integer("Size"), preferredBlockSizeBytes: disk.integer("Preferred Block Size"),
                                 writable: PortValue.bool(disk.property("Writable")), fileSystems: cached ?? fileSystems(on: disk))
                }
            }
        }
        // A removal during Disk Arbitration must not attach old media or rates to a new card.
        guard PortValue.bool(slot.property("Card Present")) == true,
              PortValue.uint(properties["ConnectionCount"]) == slot.integer("ConnectionCount") else { return nil }
        return decode(slot: properties, transport: transport, media: media)
    }

    static func decode(slot: [String: Any], transport: [String: Any]? = nil, media: Media? = nil) -> Port? {
        guard let number = number(slot) else { return nil }
        let present = PortValue.bool(slot["Card Present"])
        let card = present == true ? slot : [:]
        let state = present == true ? transport : nil
        let disk = present == true ? media : nil
        func description(_ key: String) -> String? {
            guard let text = PortValue.text(state?[key]), text != "Unknown" else { return nil }
            return text
        }
        let inspection = SDCardInspection(
            cardPresent: present, hostSupportsUHSII: PortValue.bool(slot["Host Supports UHS-II"]),
            busVoltageMillivolts: PortValue.uint(slot["Bus Voltage"]),
            authorizationPending: PortValue.bool(card["AuthorizationPending"]),
            transportActive: PortValue.bool(state?["Active"]),
            transportRestricted: PortValue.bool(state?["TRM_TransportRestricted"]),
            cardType: PortValue.text(card["Card Type"]) ?? description("Card Type Description"),
            specificationVersion: PortValue.text(card["Specification Version"]) ?? description("Specification Version Description"),
            speedClass: description("Speed Class Description"), speedClassCode: PortValue.uint(card["Speed Class"]),
            cardSupportsUHSII: PortValue.bool(card["UHS-II Supported"]),
            uhsIIModeEnabled: PortValue.bool(card["UHS-II Mode Enabled"]),
            writeProtected: PortValue.bool(card["Write Protect Enabled"]),
            csdWriteProtected: PortValue.bool(card["CSD Protect Enabled"]), blockCount: PortValue.uint(card["Block Count"]),
            capacityBytes: disk?.capacityBytes, preferredBlockSizeBytes: disk?.preferredBlockSizeBytes,
            writable: disk?.writable, fileSystems: disk?.fileSystems, storageDriverID: disk?.driverID)
        var links: [PortLink] = []
        if let active = inspection.transportActive {
            links.append(PortLink(protocolName: "SD", active: active, negotiatedGbps: nil, hostMaximumGbps: nil,
                                  cableMaximumGbps: nil, partnerMaximumGbps: nil, lanes: nil,
                                  restricted: inspection.transportRestricted, details: []))
        }
        return Port(kind: .sdxc, number: number, connected: present,
                    activeTransports: present == false ? [] : card["TransportsActive"] as? [String],
                    connectionCount: PortValue.uint(slot["ConnectionCount"]), overcurrentCount: nil,
                    links: links, sessionKey: disk?.entryID.map(sessionKey), sdCard: inspection)
    }

    private static func sessionKey(_ entryID: UInt64) -> String { "SD:\(entryID)" }

    /// Manual refresh and inventory changes pass nil. Retry a missing kind while a card is mounting.
    static func previousFileSystems(_ previous: [Port]?, number: Int, driverID: UInt64?, entryID: UInt64?) -> [String]? {
        guard let driverID, let entryID else { return nil }
        return previous?.first {
            $0.kind == .sdxc && $0.number == number && $0.connected == true &&
            $0.sessionKey == sessionKey(entryID) && $0.sdCard?.storageDriverID == driverID
        }?.sdCard?.fileSystems
    }

    private static func registryID(_ entry: RegistryEntry) -> UInt64? {
        var identifier: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(entry.handle, &identifier) == KERN_SUCCESS ? identifier : nil
    }

    /// Only a unique direct child is eligible. A partition or an unrelated drive cannot supply card capacity.
    private static func child<T>(of parent: RegistryEntry, matching type: String,
                                 read: (RegistryEntry) -> T?) -> T? {
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(parent.handle, kIOServicePlane, &iterator) == KERN_SUCCESS,
              iterator != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: T?
        var found = false
        while case let handle = IOIteratorNext(iterator), handle != IO_OBJECT_NULL {
            defer { IOObjectRelease(handle) }
            guard IOObjectConformsTo(handle, type) != 0 else { continue }
            guard !found else { return nil }
            found = true
            result = read(RegistryEntry(handle: handle))
        }
        return IOIteratorIsValid(iterator) != 0 ? result : nil
    }

    /// A filesystem may occupy the entire card or a child volume. Read the kind only.
    private static func fileSystems(on disk: RegistryEntry) -> [String]? {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return nil }
        var kinds = Set<String>()
        func inspect(_ media: io_service_t) {
            guard let device = DADiskCreateFromIOMedia(kCFAllocatorDefault, session, media),
                  let description = DADiskCopyDescription(device) as NSDictionary?,
                  let kind = PortValue.text(description[kDADiskDescriptionVolumeKindKey]) else { return }
            kinds.insert(kind)
        }
        inspect(disk.handle)
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryCreateIterator(disk.handle, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively),
                                            &iterator) == KERN_SUCCESS, iterator != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let handle = IOIteratorNext(iterator), handle != IO_OBJECT_NULL {
            defer { IOObjectRelease(handle) }
            if IOObjectConformsTo(handle, "IOMedia") != 0 { inspect(handle) }
        }
        return IOIteratorIsValid(iterator) != 0 && !kinds.isEmpty ? kinds.sorted() : nil
    }
}
