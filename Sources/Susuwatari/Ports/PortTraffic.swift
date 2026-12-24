// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Driver byte deltas for this attachment, independent of the negotiated link.
public enum PortTraffic: Encodable, Sendable {
    case storage(readBytesPerSecond: Double?, writtenBytesPerSecond: Double?)
    case network(receivedBytesPerSecond: Double?, sentBytesPerSecond: Double?)

    var section: HardwareSection {
        func rate(_ bytes: Double?) -> String? { bytes.map { String(format: "%.3g MB/s", $0 / 1_000_000) } }
        let fields: [HardwareField]
        switch self {
        case .storage(let read, let written):
            fields = [.init("Card read", rate(read)), .init("Card write", rate(written))]
        case .network(let received, let sent):
            fields = [.init("Received", rate(received)), .init("Sent", rate(sent))]
        }
        return HardwareSection("Measured traffic", fields)
    }
}

/// A USB Ethernet controller has two independent links. This describes the USB side only.
public struct USBUplink: Encodable, Sendable {
    public let connector: String?
    public let adapterMbps: Double?
    public let lowestReportedMbps: Double?
    public let slowerThanEthernet: Bool?

    package init(connector: String?, adapterMbps: Double?, lowestReportedMbps: Double?, ethernetGbps: Double?) {
        self.connector = connector
        self.adapterMbps = adapterMbps
        self.lowestReportedMbps = lowestReportedMbps
        if let lowestReportedMbps, let ethernetGbps {
            slowerThanEthernet = lowestReportedMbps < ethernetGbps * 1_000
        } else { slowerThanEthernet = nil }
    }

    public var section: HardwareSection {
        var fields: [HardwareField] = [
            .init("Upstream port", connector),
            .init("Adapter USB link", portUnit(adapterMbps.map { $0 / 1_000 }, "Gb/s")),
            .init("Lowest reported USB link rate", portUnit(lowestReportedMbps.map { $0 / 1_000 }, "Gb/s"))
        ]
        if slowerThanEthernet == true {
            fields.append(.init("Bandwidth limit", "The USB path has a lower signaling rate than the Ethernet link."))
        }
        return .init("USB uplink", fields)
    }
}
