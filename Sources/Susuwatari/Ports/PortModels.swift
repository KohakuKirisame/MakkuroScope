// SPDX-License-Identifier: AGPL-3.0-only
import Foundation

public struct PortConnection: Encodable, Sendable {
    public let orientation: String?
    public let powerRole: String?
    public let dataRole: String?
    public let ccActive: Bool?
    public let pdActive: Bool?
    public let pdRevision: Int?
    public let provisionedTransports: [String]?
    public let unauthorizedTransports: [String]?
    public let supportedTransports: [String]?
    public let partnerIdentity: [HardwareField]
    public let controllerFields: [HardwareField]
    package var fields: [HardwareField] {
        [HardwareField("Orientation", orientation), HardwareField("Power role", powerRole),
         HardwareField("Data role", dataRole), HardwareField("CC active", portYes(ccActive)),
         HardwareField("USB-PD active", portYes(pdActive)),
         HardwareField("PD major revision (reported)", pdRevision.map(String.init)),
         HardwareField("Host protocols (reported)", supportedTransports?.joined(separator: ", ")),
         HardwareField("Provisioned", provisionedTransports?.joined(separator: ", ")),
         HardwareField("Unauthorized", unauthorizedTransports?.joined(separator: ", "))] + controllerFields + partnerIdentity
    }
}

public struct PortCable: Encodable, Sendable {
    /// A hash of an explicit cable serial identity, used locally only.
    public let profileKey: String?
    public let vendorID: UInt16?
    public let productID: UInt16?
    public let xid: UInt32?
    public let productType: String?
    public let maxCurrentAmps: Double?
    public let maxVoltageVolts: Double?
    public let ratedPowerWatts: Double?
    public let maxDataGbps: Double?
    public let supportsVideo: Bool?
    public let identity: [HardwareField]
    public let warnings: [String]
    enum CodingKeys: String, CodingKey {
        case vendorID, productID, xid, productType, maxCurrentAmps, maxVoltageVolts,
             ratedPowerWatts, maxDataGbps, supportsVideo, identity, warnings
    }
    package var fields: [HardwareField] {
        [HardwareField("Type (declared)", productType), HardwareField("Vendor ID", vendorID.map { String(format: "%04X", $0) }),
         HardwareField("Product ID", productID.map { String(format: "%04X", $0) }),
         HardwareField("USB-IF XID (product certification)", xid.map(String.init)),
         HardwareField("Maximum current (declared)", portUnit(maxCurrentAmps, "A")),
         HardwareField("VBUS voltage rating", portUnit(maxVoltageVolts, "V")),
         HardwareField("PD power ceiling (derived from declaration)", portUnit(ratedPowerWatts, "W")),
         HardwareField("Data capability (declared)", portUnit(maxDataGbps, "Gb/s")),
         HardwareField("DisplayPort capability (declared)", portYes(supportsVideo)),
         HardwareField("Individual cable identity", profileKey == nil ? "Unavailable" : "Available locally")] + identity
    }
}

public struct PortLink: Encodable, Sendable {
    public let protocolName: String
    public let active: Bool?
    /// Signaling bandwidth, never measured application throughput.
    public let negotiatedGbps: Double?
    public let hostMaximumGbps: Double?
    public let cableMaximumGbps: Double?
    public let partnerMaximumGbps: Double?
    public let lanes: Int?
    public let restricted: Bool?
    public let details: [HardwareField]
    public var receiveGbps: Double? = nil
    public var receiveLanes: Int? = nil
    public var diagnosis: String? = nil
    public var evidence: [String] = []
    package var fields: [HardwareField] {
        var rows = [HardwareField("Active", portYes(active)),
            HardwareField("Host signaling capability", portUnit(hostMaximumGbps, "Gb/s"))]
        if active == true || restricted == true || diagnosis != nil {
            rows += [HardwareField("Negotiated transmit bandwidth", portUnit(negotiatedGbps, "Gb/s")),
                HardwareField("Negotiated receive bandwidth", portUnit(receiveGbps, "Gb/s")),
                HardwareField("Verified operating lower bound", active == true ? portUnit(negotiatedGbps, "Gb/s signaling") : nil),
                HardwareField("Cable maximum (declared)", portUnit(cableMaximumGbps, "Gb/s")),
                HardwareField("Partner maximum (reported)", portUnit(partnerMaximumGbps, "Gb/s")),
                HardwareField("Transmit lanes", lanes.map(String.init)), HardwareField("Receive lanes", receiveLanes.map(String.init)),
                HardwareField("Transport restricted", portYes(restricted)), HardwareField("Diagnosis", diagnosis)]
            rows += details + evidence.enumerated().map { HardwareField("Evidence \($0.offset + 1)", $0.element) }
        }
        return rows.filter { $0.value != nil }
    }
}

public struct PortHealth: Encodable, Sendable {
    /// Per-root cumulative errors. Never sum HS/SS records into unique incidents.
    public var controllerCounters: [HardwareField] = []
    public var rootFaults: [String: UInt64] = [:]
    public let errorCount: UInt64?
    public let resetCount: UInt64?
    public let unexpectedDisconnectCount: UInt64?
    public let plugEventCount: UInt64?
    public let liquidDetected: Bool?
    public let mitigationsEnabled: Bool?
    public let pinStates: [HardwareField]
    public let counters: [HardwareField]
    public let liquidState: String?
    package var fields: [HardwareField] {
        [HardwareField("Errors (reported total)", errorCount.map(String.init)),
         HardwareField("Resets (reported total)", resetCount.map(String.init)),
         HardwareField("Unexpected disconnects (reported total)", unexpectedDisconnectCount.map(String.init)),
         HardwareField("Plug events (reported total)", plugEventCount.map(String.init)),
         HardwareField("Liquid detected", portYes(liquidDetected)),
         HardwareField("Liquid mitigation enabled", portYes(mitigationsEnabled)),
         HardwareField("Liquid detection state", liquidState)] + counters + pinStates
    }
}

func portYes(_ value: Bool?) -> String? { value.map { $0 ? "Yes" : "No" } }
func portUnit(_ value: Double?, _ unit: String) -> String? { value.map { String(format: "%.3g %@", $0, unit) } }
