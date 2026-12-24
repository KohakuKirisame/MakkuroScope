// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
@testable import Susuwatari

private func syntheticSDMedia(_ entryID: UInt64) -> SDCardCollector.Media {
    .init(driverID: 837_001, entryID: entryID, capacityBytes: 64_000_000_000,
          preferredBlockSizeBytes: 512, writable: false, fileSystems: ["exfat"])
}

@Test func sdEmptySlotKeepsHostReadingsAndDiscardsStaleMedia() throws {
    let slot: [String: Any] = ["BuiltIn": true, "PortNumber": 1, "Card Present": false, "ConnectionCount": 0,
                               "Bus Voltage": 3300, "Host Supports UHS-II": true, "AuthorizationPending": true,
                               "TransportsActive": ["SD"], "Card Type": "SDXC", "UHS-II Mode Enabled": true]
    let port = try #require(SDCardCollector.decode(slot: slot, transport: ["Active": true, "TRM_TransportRestricted": true],
                                                  media: syntheticSDMedia(837_002)))
    let reader = try #require(port.sdCard)
    #expect(port.kind == .sdxc && port.number == 1 && port.connected == false)
    #expect(port.connectionCount == 0 && port.activeTransports == [] && port.links.isEmpty)
    #expect(reader.hostSupportsUHSII == true && reader.busVoltageMillivolts == 3300)
    #expect(reader.authorizationPending == nil && reader.transportRestricted == nil)
    #expect(reader.cardType == nil && reader.uhsIIModeEnabled == nil && reader.capacityBytes == nil)
    #expect(reader.storageDriverID == nil && port.sessionKey == nil)
    #expect(reader.sections.map(\.title) == ["SDXC reader"])
}

@Test func sdCardSeparatesCapabilitiesModeProtectionAndWholeMedia() throws {
    let slot: [String: Any] = ["BuiltIn": true, "PortNumber": 2, "Card Present": true, "TransportsActive": ["SD"],
                               "Host Supports UHS-II": true, "UHS-II Supported": true, "UHS-II Mode Enabled": false,
                               "Card Type": "SDXC", "Specification Version": "4.0", "Speed Class": 4,
                               "Write Protect Enabled": true, "CSD Protect Enabled": false, "Block Count": 125_000_000,
                               "Serial Number": "SYNTHETIC-PRIVATE", "Volume Name": "SYNTHETIC-PRIVATE"]
    let state: [String: Any] = ["Active": true, "TRM_TransportRestricted": false, "Speed Class Description": "Class 10"]
    let port = try #require(SDCardCollector.decode(slot: slot, transport: state, media: syntheticSDMedia(837_002)))
    let card = try #require(port.sdCard)
    #expect(port.connected == true && port.activeTransports == ["SD"] && port.links.count == 1)
    #expect(port.links.first?.active == true && port.links.first?.negotiatedGbps == nil)
    #expect(card.cardType == "SDXC" && card.specificationVersion == "4.0" && card.speedClass == "Class 10")
    #expect(card.cardSupportsUHSII == true && card.uhsIIModeEnabled == false)
    #expect(card.writeProtected == true && card.csdWriteProtected == false && card.writable == false)
    #expect(card.blockCount == 125_000_000 && card.preferredBlockSizeBytes == 512)
    #expect(card.capacityBytes == 64_000_000_000 && card.fileSystems == ["exfat"])
    #expect(card.sections.flatMap(\.rows).contains(HardwareField("UHS-II mode enabled", "No")))
    let json = String(decoding: try JSONEncoder().encode(port), as: UTF8.self)
    #expect(json.contains("\"sdCard\"") && !json.contains("SYNTHETIC-PRIVATE"))
    #expect(!json.contains("837001") && !json.contains("837002") && !json.contains("storageDriverID"))
}

@Test func sdPendingAuthorizationAndUnavailableReadingsRemainDistinct() throws {
    let slot: [String: Any] = ["BuiltIn": true, "Slot": 3, "Card Present": true, "AuthorizationPending": true,
                               "Bus Voltage": 0, "Block Count": 0, "Speed Class": 0, "Write Protect Enabled": 2]
    let state: [String: Any] = ["Active": false, "TRM_TransportRestricted": true, "Card Type Description": "SDHC",
                                "Speed Class Description": "Unknown", "Specification Version Description": "Unknown"]
    let port = try #require(SDCardCollector.decode(slot: slot, transport: state))
    let card = try #require(port.sdCard)
    #expect(port.number == 3 && port.connected == true && port.sessionKey == nil)
    #expect(card.transportActive == false && card.transportRestricted == true && card.authorizationPending == true)
    #expect(card.cardType == "SDHC" && card.specificationVersion == nil && card.speedClass == nil)
    #expect(card.busVoltageMillivolts == 0 && card.blockCount == 0 && card.speedClassCode == 0)
    #expect(card.capacityBytes == nil && card.writeProtected == nil && card.writable == nil)
    #expect(SDCardCollector.decode(slot: ["BuiltIn": false, "PortNumber": 1]) == nil)
    #expect(SDCardCollector.decode(slot: ["BuiltIn": true]) == nil)
    let unknown = try #require(SDCardCollector.decode(slot: ["BuiltIn": true, "PortNumber": 1, "ConnectionActive": true]))
    #expect(unknown.connected == nil && unknown.activeTransports == nil)
}

@Test func sdReplacementInSameReaderInvalidatesSessionAndFileSystems() throws {
    let slot: [String: Any] = ["BuiltIn": true, "PortNumber": 1, "Card Present": true]
    let first = try #require(SDCardCollector.decode(slot: slot, media: syntheticSDMedia(101)))
    let next = try #require(SDCardCollector.decode(slot: slot, media: syntheticSDMedia(102)))
    #expect(first.sdCard?.storageDriverID == next.sdCard?.storageDriverID && first.sessionKey != next.sessionKey)
    #expect(SDCardCollector.previousFileSystems([first], number: 1, driverID: 837_001, entryID: 101) == ["exfat"])
    #expect(SDCardCollector.previousFileSystems([first], number: 1, driverID: 837_001, entryID: 102) == nil)
    #expect(SDCardCollector.previousFileSystems([first], number: 2, driverID: 837_001, entryID: 101) == nil)
    #expect(SDCardCollector.previousFileSystems([first], number: 1, driverID: 837_003, entryID: 101) == nil)
    #expect(SDCardCollector.previousFileSystems(nil, number: 1, driverID: 837_001, entryID: 101) == nil)
}
