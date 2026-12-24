// SPDX-License-Identifier: AGPL-3.0-only
import Darwin
import Foundation

public struct EthernetInspection: Encodable, Sendable {
    public enum Duplex: String, Encodable, Sendable { case full, half }
    public enum Medium: String, Encodable, Sendable {
        case twistedPair, optical, twinax, copper

        var label: String {
            switch self {
            case .twistedPair: "Twisted pair"
            case .optical: "Optical"
            case .twinax: "Twinax"
            case .copper: "Copper"
            }
        }
    }

    // Local sampler and topology joins only. Neither identifier enters the snapshot JSON.
    let interfaceName: String
    package let usbDeviceEntryID: UInt64?
    public let builtIn: Bool?
    public let attachment: String
    public let mtuBytes: Int?
    public let supportedMedia: [String]?
    public let hostMaximumGbps: Double?
    public let configuredMedia: String?
    public let linkActive: Bool?
    public let activeMedia: String?
    public let negotiatedGbps: Double?
    public let duplex: Duplex?
    public let cableMedium: Medium?

    enum CodingKeys: String, CodingKey {
        case builtIn, attachment, mtuBytes, supportedMedia, hostMaximumGbps, configuredMedia
        case linkActive, activeMedia, negotiatedGbps, duplex, cableMedium
    }

    public var sections: [HardwareSection] {
        [HardwareSection("Ethernet adapter", [
            HardwareField("Built-in", portYes(builtIn)),
            HardwareField("Hardware bus", attachment),
            HardwareField("Supported Ethernet modes", supportedMedia?.joined(separator: ", ")),
            HardwareField("Highest supported rate", portUnit(hostMaximumGbps, "Gb/s")),
            HardwareField("Configured mode", configuredMedia),
            HardwareField("MTU (bytes)", mtuBytes.map(String.init))
        ])] + cableSections
    }

    public var cableSections: [HardwareSection] {
        var link = [HardwareField("Status", linkActive.map { $0 ? "Link up" : "Link down" } ?? "Unknown")]
        if linkActive == true {
            link += [HardwareField("Active Ethernet mode", activeMedia),
                     HardwareField("Negotiated link speed", portUnit(negotiatedGbps, "Gb/s")),
                     HardwareField("Duplex", duplex.map { $0 == .full ? "Full duplex" : "Half duplex" })]
        }
        var cable: [HardwareField] = []
        if linkActive == true {
            cable.append(HardwareField("Cable medium", cableMedium?.label))
            cable.append(HardwareField("Cable rating", "Link speed cannot establish the cable category or maximum rating."))
        } else {
            cable.append(HardwareField("Cable presence", "A cable can be plugged in without an active link."))
        }
        return [HardwareSection("Ethernet link", link), HardwareSection("Ethernet cable", cable)]
    }
}

/// Keep the driver's requested mode, active word and advertised media list independent.
struct EthernetMedia {
    let current: Int32
    let active: Int32
    let status: Int32
    let supported: [Int32]?

    struct Mode: Hashable {
        let name: String
        let gbps: Double
        let medium: EthernetInspection.Medium

        init(_ name: String, _ gbps: Double, _ medium: EthernetInspection.Medium) {
            self.name = name
            self.gbps = gbps
            self.medium = medium
        }
    }

    // Darwin net/if_media.h splits extended subtypes across two bit ranges.
    // Keep both so, for example, IFM_X(65) never aliases IFM_MANUAL.
    private static func subtype(_ word: Int32) -> Int32? {
        guard word & IFM_NMASK == IFM_ETHER, word & IFM_LOOP == 0 else { return nil }
        return (word & IFM_TMASK_COMPAT) | ((word & IFM_TMASK_EXT) >> IFM_TMASK_EXT_SHIFT)
    }

    // Only physical cable standards. An internal MAC/PHY interface or a backplane
    // mode does not identify a cable on the other side of a transceiver.
    private static let modes: [Int32: Mode] = [
        IFM_10_T: Mode("10BASE-T", 0.01, .twistedPair),
        IFM_100_TX: Mode("100BASE-TX", 0.1, .twistedPair),
        IFM_100_T4: Mode("100BASE-T4", 0.1, .twistedPair),
        IFM_100_T2: Mode("100BASE-T2", 0.1, .twistedPair),
        IFM_1000_T: Mode("1000BASE-T", 1, .twistedPair),
        IFM_2500_T: Mode("2.5GBASE-T", 2.5, .twistedPair),
        IFM_5000_T: Mode("5GBASE-T", 5, .twistedPair),
        IFM_10G_T: Mode("10GBASE-T", 10, .twistedPair),
        IFM_100_FX: Mode("100BASE-FX", 0.1, .optical),
        IFM_1000_LX: Mode("1000BASE-LX", 1, .optical),
        IFM_1000_SX: Mode("1000BASE-SX", 1, .optical),
        IFM_1000_CX: Mode("1000BASE-CX", 1, .copper),
        IFM_10G_LR: Mode("10GBASE-LR", 10, .optical),
        IFM_10G_SR: Mode("10GBASE-SR", 10, .optical),
        IFM_10G_ER: Mode("10GBASE-ER", 10, .optical),
        IFM_10G_CX4: Mode("10GBASE-CX4", 10, .copper),
        IFM_10G_CR1: Mode("10GBASE-CR1", 10, .twinax),
        32: Mode("2.5GBASE-SX", 2.5, .optical),
        33: Mode("10GBASE-Twinax", 10, .twinax),
        34: Mode("10GBASE-Twinax-Long", 10, .twinax),
        35: Mode("10GBASE-LRM", 10, .optical),
        52: Mode("100BASE-T", 0.1, .twistedPair),
        53: Mode("25GBASE-CR", 25, .twinax),
        55: Mode("25GBASE-SR", 25, .optical),
        58: Mode("25GBASE-LR", 25, .optical),
        59: Mode("10GBASE-AOC", 10, .optical),
        60: Mode("25GBASE-ACC", 25, .copper),
        61: Mode("25GBASE-AOC", 25, .optical),
        65: Mode("25GBASE-T", 25, .twistedPair)
    ]

    var linkActive: Bool? {
        guard status & IFM_AVALID != 0, active & IFM_LOOP == 0 else { return nil }
        guard status & IFM_ACTIVE != 0 else { return false }
        guard let subtype = Self.subtype(active), subtype != IFM_NONE else { return nil }
        return true
    }

    var liveMode: Mode? {
        guard linkActive == true, let subtype = Self.subtype(active) else { return nil }
        return Self.modes[subtype]
    }

    var duplex: EthernetInspection.Duplex? {
        guard linkActive == true else { return nil }
        switch active & (IFM_FDX | IFM_HDX) {
        case IFM_FDX: return .full
        case IFM_HDX: return .half
        default: return nil
        }
    }

    var configuredMedia: String? {
        guard let subtype = Self.subtype(current) else { return nil }
        switch subtype {
        case IFM_AUTO: return "Autoselect"
        case IFM_MANUAL: return "Manual"
        case IFM_NONE: return "None"
        default: return Self.modes[subtype]?.name
        }
    }

    var advertised: (modes: [String]?, maximum: Double?) {
        guard let supported else { return (nil, nil) }
        var known = Set<Mode>()
        var complete = true
        for word in supported {
            guard let subtype = Self.subtype(word), subtype > IFM_NONE else { continue }
            if let mode = Self.modes[subtype] { known.insert(mode) } else { complete = false }
        }
        let modes = known.sorted { ($0.gbps, $0.name) < ($1.gbps, $1.name) }
        guard let maximum = modes.last?.gbps else { return (nil, nil) }
        // A missing or newer mode must never turn a partial list into a false ceiling.
        if let liveMode, liveMode.gbps > maximum { complete = false }
        return (modes.map(\.name), complete ? maximum : nil)
    }
}
