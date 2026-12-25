// SPDX-License-Identifier: AGPL-3.0-only

import Testing
@testable import Susuwatari

private func cardBacking(_ transport: String = "Secure Digital", location: String? = "Internal",
                         native: Bool = true, removable: Bool? = true, writable: Bool? = true) -> DriveVolumes.Backing {
    .init(transport: transport, location: location, nativeSD: native, removable: removable, writable: writable)
}

@Test func nativeSDRequiresRemovableWritablePhysicalMedia() {
    #expect(DriveVolumes.eligible([cardBacking()], deviceInternal: true))
    #expect(DriveVolumes.eligible([cardBacking("SD")], deviceInternal: false))
    #expect(DriveVolumes.eligible([cardBacking(location: "External")], deviceInternal: true))
    for flag: Bool? in [false, nil] {
        #expect(!DriveVolumes.eligible([cardBacking(removable: flag)], deviceInternal: true))
        #expect(!DriveVolumes.eligible([cardBacking(writable: flag)], deviceInternal: true))
    }
    #expect(!DriveVolumes.eligible([cardBacking(native: false)], deviceInternal: true))
    #expect(!DriveVolumes.eligible([cardBacking("USB")], deviceInternal: true))
    #expect(!DriveVolumes.eligible([cardBacking(location: nil)], deviceInternal: true))
}

@Test func driveEligibilityChecksAllPhysicalStoresBehindAPFS() {
    let usb = DriveVolumes.Backing(transport: "USB", location: "External", nativeSD: false,
                                   removable: false, writable: true)
    let system = DriveVolumes.Backing(transport: "Apple Fabric", location: "Internal", nativeSD: false,
                                      removable: false, writable: true)
    #expect(DriveVolumes.eligible([usb], deviceInternal: false))
    #expect(!DriveVolumes.eligible([usb], deviceInternal: true))
    #expect(!DriveVolumes.eligible([system], deviceInternal: true))
    #expect(!DriveVolumes.eligible([usb, system], deviceInternal: false))
    #expect(!DriveVolumes.eligible([usb, cardBacking()], deviceInternal: false))
    #expect(!DriveVolumes.eligible([cardBacking(), system], deviceInternal: true))
    #expect(!DriveVolumes.eligible([], deviceInternal: false))
    for transport in ["Virtual Interface", "Unknown", "Apple Fabric"] {
        let invalid = cardBacking(transport, location: "External", native: false)
        #expect(!DriveVolumes.eligible([usb, invalid], deviceInternal: false))
    }
}

@Test func driveSelectionDistinguishesReplacementCardsInTheSameReader() {
    func volume(mediaID: UInt64, free: UInt64 = 10, path: String = "/Volumes/Card") -> DriveVolume {
        .init(name: "Card", mountPath: path, fileSystem: "exfat", availableBytes: free,
              capacityBytes: 100, connection: "Secure Digital",
              identity: .init(device: 1, fsid0: 2, fsid1: 3, source: "/dev/disk99s1", physicalMedia: [1, mediaID]))
    }
    let selected = volume(mediaID: 42)
    #expect(selected.isSameMount(as: volume(mediaID: 42, free: 8)))
    #expect(!selected.isSameMount(as: volume(mediaID: 42, path: "/Volumes/Other")))
    #expect(selected.id == volume(mediaID: 43).id)
    #expect(!selected.isSameMount(as: volume(mediaID: 43)))
}
