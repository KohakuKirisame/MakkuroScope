// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

/// Reader capability, card declarations, selected mode and whole-media state are separate observations.
public struct SDCardInspection: Encodable, Sendable {
    public let cardPresent: Bool?
    public let hostSupportsUHSII: Bool?
    public let busVoltageMillivolts: UInt64?
    public let authorizationPending: Bool?
    public let transportActive: Bool?
    public let transportRestricted: Bool?
    public let cardType: String?
    public let specificationVersion: String?
    public let speedClass: String?
    public let speedClassCode: UInt64?
    public let cardSupportsUHSII: Bool?
    public let uhsIIModeEnabled: Bool?
    public let writeProtected: Bool?
    public let csdWriteProtected: Bool?
    public let blockCount: UInt64?
    public let capacityBytes: UInt64?
    public let preferredBlockSizeBytes: UInt64?
    public let writable: Bool?
    public let fileSystems: [String]?
    // The storage driver can span many cards. Only compare counters within one media session.
    let storageDriverID: UInt64?

    enum CodingKeys: String, CodingKey {
        case cardPresent, hostSupportsUHSII, busVoltageMillivolts, authorizationPending
        case transportActive, transportRestricted
        case cardType, specificationVersion, speedClass, speedClassCode, cardSupportsUHSII, uhsIIModeEnabled
        case writeProtected, csdWriteProtected, blockCount, capacityBytes, preferredBlockSizeBytes, writable, fileSystems
    }

    public var sections: [HardwareSection] {
        var sections = [HardwareSection("SDXC reader", [
            HardwareField("Card present", portYes(cardPresent)),
            HardwareField("Reader supports UHS-II", portYes(hostSupportsUHSII)),
            HardwareField("Bus voltage (reported)", busVoltageMillivolts.map { "\($0) mV" })
        ])]
        guard cardPresent == true else { return sections }
        var card = [
            HardwareField("Card type", cardType),
            HardwareField("SD specification version", specificationVersion),
            HardwareField("Speed class (declared)", speedClass),
            HardwareField("Card supports UHS-II", portYes(cardSupportsUHSII)),
            HardwareField("UHS-II mode enabled", portYes(uhsIIModeEnabled)),
            HardwareField("SD transport active", portYes(transportActive)),
            HardwareField("Transport restricted", portYes(transportRestricted)),
            HardwareField("Authorization pending", portYes(authorizationPending))
        ]
        if speedClass == nil, let speedClassCode {
            card.append(HardwareField("Speed class code", String(speedClassCode)))
        }
        sections.append(HardwareSection("SD card", card))
        sections.append(HardwareSection("SD media", [
            HardwareField("Card capacity", capacityBytes.map { bytes in
                guard let count = Int64(exactly: bytes) else { return "\(bytes) B" }
                return ByteCountFormatter.string(fromByteCount: count, countStyle: .decimal)
            }),
            HardwareField("Card block count", blockCount.map(String.init)),
            HardwareField("Preferred block size", preferredBlockSizeBytes.map { "\($0) B" }),
            HardwareField("Write protection enabled", portYes(writeProtected)),
            HardwareField("CSD write protection", portYes(csdWriteProtected)),
            HardwareField("Media writable", portYes(writable)),
            HardwareField("File systems", fileSystems?.joined(separator: ", "))
        ]))
        return sections
    }
}
