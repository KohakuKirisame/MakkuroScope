// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import IOKit

struct PortIdentity: Hashable {
    let kind: Port.Kind
    let number: Int
    static func parse(_ p: [String: Any], parent: Bool) -> Self? {
        let prefix = parent ? "Parent" : ""
        guard let number = PortValue.int(p[parent ? "ParentBuiltInPortNumber" : "PortNumber"]), number > 0 else { return nil }
        let description = PortValue.kind(p["\(prefix)PortTypeDescription"])
        let type = PortValue.int(p[parent ? "ParentBuiltInPortType" : "PortType"])
        let numeric: Port.Kind? = type == 2 ? .usbC : type == 17 ? .magSafe : nil
        if let description, let numeric, description != numeric { return nil }
        guard let kind = description ?? numeric else { return nil }
        return Self(kind: kind, number: number)
    }
}

/// Registry values and handles are scoped to one collection; no raw registry dump is retained.
enum PortCollector {
    struct Record { let identity: PortIdentity; let properties: [String: Any] }
    private static let identityKeys = ["ParentPortTypeDescription", "ParentBuiltInPortType", "ParentBuiltInPortNumber"]
    private static let hpmKeys = ["BuiltIn", "ConnectionUUID", "PortTypeDescription", "PortType", "PortNumber", "ConnectionActive",
        "TransportsActive", "TransportsSupported", "TransportsProvisioned", "TransportsUnauthorized", "PlugOrientation",
        "ConnectionCount", "Plug Event Count", "Overcurrent Count", "Pin Configuration", "DisplayPortPinAssignment",
        "LDCM_LiquidDetected", "LDCM_MitigationsEnabled", "LDCM_StateDescription", "LDCM_MeasurementStatusDescription",
        "UserAuthorizationStatusDescription", "ActiveCable", "OpticalCable", "Error Count", "Reset Count",
        "Unexpected Disconnect Count", "PowerRoleDescription", "DataRoleDescription"]
    private static let transportKeys = ["Active", "DataRateDescription", "GenerationDescription", "SuperSpeedSignalingDescription",
        "Tunneled", "TRM_TransportRestricted", "LinkRateDescription", "LaneCount", "MaxLaneCount", "SinkCount", "DFP Type Description",
        "TunneledTransportsProvisioned", "TunneledTransportsSupported", "PowerRoleDescription", "DataRoleDescription",
        "DataRole", "PortDataRoleDescription", "RoleDescription", "DriverStatusDescription", "HPD_StateDescription", "Specification Revision", "TransportStateDescription", "Vendor ID (SOP1)", "Product ID (SOP1)"]
    private static let sopKeys = ["ComponentName", "Metadata", "Specification Revision", "Serial Number"]

    private static func properties(_ entry: RegistryEntry, keys: [String]) -> [String: Any] {
        var result: [String: Any] = [:]
        for key in keys { if let value = entry.property(key) { result[key] = value } }
        return result
    }
    private static func records(_ service: String, keys: [String]) -> [Record] {
        RegistryEntry.collect(service) { entry in
            let p = properties(entry, keys: identityKeys + keys)
            guard let identity = PortIdentity.parse(p, parent: true) else { return nil }
            return Record(identity: identity, properties: p)
        } ?? []
    }
    static func unique(_ rows: [Record]) -> [PortIdentity: [String: Any]] {
        Dictionary(grouping: rows, by: \.identity).compactMapValues { $0.count == 1 ? $0[0].properties : nil }
    }
    static func capture(powerRoles: [String: String]) -> [Port]? {
        guard let roster: [Record] = RegistryEntry.collect("IOAccessoryManager", { entry in
            let p = properties(entry, keys: hpmKeys)
            guard PortValue.bool(p["BuiltIn"]) == true,
                  let identity = PortIdentity.parse(p, parent: false) else { return nil }
            return Record(identity: identity, properties: p)
        }) else { return nil }
        let hpm = unique(roster)
        guard !hpm.isEmpty else { return nil }
        let cc = unique(records("IOPortTransportStateCC", keys: transportKeys))
        let pd = unique(records("IOPortFeaturePowerSource", keys: ["Active", "PowerSourceName", "WinningPowerSourceOption"]).filter {
            PortValue.text($0.properties["PowerSourceName"]) == "USB-PD"
        })
        let sop = unique(records("IOPortTransportComponentCCUSBPDSOP", keys: sopKeys).filter {
            PortValue.text($0.properties["ComponentName"]) == "SOP"
        })
        let sopPrime = unique(records("IOPortTransportComponentCCUSBPDSOPp", keys: sopKeys).filter {
            PortValue.text($0.properties["ComponentName"]) == "SOP'"
        })
        let sopDoublePrime = unique(records("IOPortTransportComponentCCUSBPDSOPpp", keys: sopKeys).filter {
            PortValue.text($0.properties["ComponentName"]) == "SOP''"
        })
        let transports = [("USB 2", "IOPortTransportStateUSB2"), ("USB 3", "IOPortTransportStateUSB3"),
                          ("DisplayPort", "IOPortTransportStateDisplayPort"), ("USB4 / Thunderbolt", "IOPortTransportStateCIO")]
            .map { ($0.0, unique(records($0.1, keys: transportKeys))) }
        let thunderbolt = PortThunderbolt.capture()
        let usbStats = PortRootHealth.capture()
        let controllerTotals = ControllerCounters.capture(for: Array(hpm.keys))
        return hpm.map { identity, p in
            let c = cc[identity], d = pd[identity], partner = sop[identity], marker = sopPrime[identity]
            let metadata = marker?["Metadata"] as? [String: Any]
            let cable: PortCable?
            if let metadata {
                cable = PortCableDecoder.decode(metadata: metadata,
                    revision: PortValue.int(marker?["Specification Revision"]),
                    serial: PortValue.text(marker?["Serial Number"]))
            } else if identity.kind == .magSafe, PortValue.bool(c?["Active"]) == true,
                      let vendor = PortValue.uint(c?["Vendor ID (SOP1)"]).flatMap(UInt16.init(exactly:)),
                      let product = PortValue.uint(c?["Product ID (SOP1)"]).flatMap(UInt16.init(exactly:)) {
                cable = PortCable(profileKey: nil, vendorID: vendor, productID: product, xid: nil,
                    productType: "MagSafe cable", maxCurrentAmps: nil, maxVoltageVolts: nil, ratedPowerWatts: nil,
                    maxDataGbps: nil, supportsVideo: nil, identity: [], warnings: [])
            } else { cable = nil }
            let input = d?["WinningPowerSourceOption"] as? [String: Any]
            let acceptsPower = PortValue.uint(input?["Max Power (mW)"]).map { $0 > 0 }
            let roles = Set(transports.compactMap { _, table -> String? in
                guard let item = table[identity], PortValue.bool(item["Active"]) == true else { return nil }
                return PortValue.text(item["DataRole"])
            })
            let connection = PortConnection(
                orientation: orientation(PortValue.int(p["PlugOrientation"])),
                powerRole: powerRoles["\(identity.kind.rawValue) \(identity.number)"],
                dataRole: roles.count == 1 ? roles.first : nil,
                ccActive: PortValue.bool(c?["Active"]), pdActive: acceptsPower == true ? true : nil,
                pdRevision: PortValue.int(partner?["Specification Revision"]),
                provisionedTransports: p["TransportsProvisioned"] as? [String],
                unauthorizedTransports: p["TransportsUnauthorized"] as? [String],
                supportedTransports: p["TransportsSupported"] as? [String],
                partnerIdentity: identityFields(partner, label: "SOP partner") + identityFields(sopDoublePrime[identity], label: "SOP'' cable"),
                controllerFields: [HardwareField("Controller reports active cable", portYes(PortValue.bool(p["ActiveCable"]))),
                    HardwareField("Controller reports optical cable", portYes(PortValue.bool(p["OpticalCable"]))),
                    HardwareField("Authorization", PortValue.text(p["UserAuthorizationStatusDescription"])),
                    HardwareField("CC state", PortValue.text(c?["TransportStateDescription"]))])
            var links = transports.compactMap { name, rows in rows[identity].map { link(name, $0, cable: cable, connected: PortValue.bool(p["ConnectionActive"])) } }
            if let t = thunderbolt[identity] {
                let cioActive = (p["TransportsActive"] as? [String]).map { $0.contains("CIO") }
                links.append(PortThunderbolt.link(t, cable: cable, connected: PortValue.bool(p["ConnectionActive"]), cioActive: cioActive))
            }
            let pins = p["Pin Configuration"] as? [String: Any]
            var health = PortHealth(errorCount: PortValue.uint(p["Error Count"]), resetCount: PortValue.uint(p["Reset Count"]),
                unexpectedDisconnectCount: PortValue.uint(p["Unexpected Disconnect Count"]),
                plugEventCount: PortValue.uint(p["Plug Event Count"]),
                liquidDetected: PortValue.bool(p["LDCM_LiquidDetected"]), mitigationsEnabled: PortValue.bool(p["LDCM_MitigationsEnabled"]),
                pinStates: ["tx1", "rx1", "tx2", "rx2", "sbu1", "sbu2"].map { HardwareField($0.uppercased(), pin(pins?[$0], sbu: $0.hasPrefix("sbu"))) }
                    + [HardwareField("DisplayPort pin assignment (reported code)", PortValue.scalar(p["DisplayPortPinAssignment"]))],
                counters: (usbStats[identity] ?? []).flatMap(\.fields), liquidState: PortValue.text(p["LDCM_StateDescription"]))
            health.controllerCounters = controllerTotals[identity]?.rows ?? []
            for root in usbStats[identity] ?? [] { health.rootFaults.merge(root.faults) { first, _ in first } }
            var findings = cable?.warnings ?? []
            if PortValue.bool(p["ConnectionActive"]) == true {
                findings += (usbStats[identity] ?? []).flatMap(\.connectionFindings)
            }
            if health.liquidDetected == true { findings.append("The controller reports liquid at this connector.") }
            if connection.unauthorizedTransports?.isEmpty == false { findings.append("macOS has not authorized one or more provisioned transports.") }
            for link in links {
                if let diagnosis = link.diagnosis { findings.append("\(link.protocolName): \(diagnosis). " + link.evidence.joined(separator: " ")) }
            }
            let provisioned = p["TransportsProvisioned"] as? [String]
            let active = p["TransportsActive"] as? [String]
            if PortValue.bool(p["ConnectionActive"]) == true, let provisioned, let active {
                let blocked = Set((p["TransportsUnauthorized"] as? [String]) ?? [])
                let pending = provisioned.filter { ["USB3", "CIO", "DisplayPort"].contains($0) && !active.contains($0) && !blocked.contains($0) }
                if !pending.isEmpty {
                    findings.append("Waiting for an active link on \(pending.joined(separator: ", ")).")
                }
            }
            return Port(kind: identity.kind, number: identity.number, connected: PortValue.bool(p["ConnectionActive"]),
                activeTransports: p["TransportsActive"] as? [String], connectionCount: PortValue.uint(p["ConnectionCount"]),
                overcurrentCount: PortValue.uint(p["Overcurrent Count"]), connection: connection, cable: cable,
                links: links, health: health, diagnostics: findings, sessionKey: PortCableDecoder.sessionKey(p["ConnectionUUID"]))
        }.sorted { $0.kind == $1.kind ? $0.number < $1.number : $0.kind == .usbC }
    }
    private static func identityFields(_ record: [String: Any]?, label: String) -> [HardwareField] {
        guard let metadata = record?["Metadata"] as? [String: Any] else { return [] }
        return ["Vendor ID", "Product ID", "Product Type Description", "Product Name", "Manufacturer Name", "Device Version"]
            .map { HardwareField("\(label): \($0)", PortValue.scalar(metadata[$0])) }
    }
    private static func orientation(_ value: Int?) -> String? {
        guard let value else { return nil }
        switch value { case 0: return "Unspecified (0)"; case 1: return "Normal (1)"; case 2: return "Flipped (2)"; default: return "Reported code \(value)" }
    }
    private static func pin(_ value: Any?, sbu: Bool) -> String? {
        guard let code = PortValue.int(value) else { return nil }
        if sbu { return code == 0 ? "Inactive" : (code == 1 || code == 2) ? "DisplayPort AUX (\(code))" : "Reported code \(code)" }
        switch code { case 0: return "Inactive"; case 1, 2: return "USB 3 pair A (\(code))"; case 3, 4: return "USB 3 pair B (\(code))"
        case 5...8: return "DisplayPort lane \(code - 5)"; default: return "Reported code \(code)" }
    }
    private static func link(_ name: String, _ p: [String: Any], cable: PortCable?, connected: Bool?) -> PortLink {
        let isDP = name == "DisplayPort", lanes = PortValue.int(p["LaneCount"])
        let perLane = PortValue.rate(p["LinkRateDescription"])
        let rate = isDP ? perLane.flatMap { r in lanes.map { r * Double($0) } } : PortValue.rate(p["DataRateDescription"])
        var details = [HardwareField("Source", "IOPortTransportState registry record"),
            HardwareField("Data rate (reported)", PortValue.text(p["DataRateDescription"])),
            HardwareField("Link rate per lane (reported)", PortValue.text(p["LinkRateDescription"])),
            HardwareField("Data role", PortValue.text(p["DataRole"])),
            HardwareField("DisplayPort role", PortValue.text(p["RoleDescription"])),
            HardwareField("Generation", PortValue.text(p["GenerationDescription"])),
            HardwareField("SuperSpeed signaling", PortValue.text(p["SuperSpeedSignalingDescription"])),
            HardwareField("Tunneled", portYes(PortValue.bool(p["Tunneled"]))),
            HardwareField("Maximum DP lanes (reported)", PortValue.scalar(p["MaxLaneCount"])),
            HardwareField("Display sinks", PortValue.scalar(p["SinkCount"])),
            HardwareField("Downstream display interface", PortValue.text(p["DFP Type Description"]))]
        for k in ["TunneledTransportsProvisioned", "TunneledTransportsSupported"] {
            details.append(HardwareField(k, (p[k] as? [String])?.joined(separator: ", ")))
        }
        details.append(HardwareField("Driver state", PortValue.text(p["DriverStatusDescription"])))
        details.append(HardwareField("Display hot-plug state", PortValue.text(p["HPD_StateDescription"])))
        let active = connected == false ? false : PortValue.bool(p["Active"])
        var result = PortLink(protocolName: name, active: active, negotiatedGbps: active == true ? rate : nil,
            hostMaximumGbps: nil, cableMaximumGbps: isDP ? nil : cable?.maxDataGbps, partnerMaximumGbps: nil,
            lanes: active == true ? lanes : nil, restricted: connected == false ? nil : PortValue.bool(p["TRM_TransportRestricted"]), details: details)
        PortLinkDiagnosis.assess(&result)
        return result
    }
    static func thunderboltRate(code: Int?, lanes: Int?) -> Double? {
        guard let code, let lanes, lanes >= 0 else { return nil }
        let perLane: Double
        switch code { case 0: perLane = 0; case 8: perLane = 10; case 4: perLane = 20; case 2: perLane = 40; default: return nil }
        return perLane * Double(lanes)
    }
    static func thunderboltLanes(_ code: Int?, transmit: Bool) -> Int? {
        switch code { case 0: 0; case 1: 1; case 2: 2; case 4: transmit ? 3 : 1; case 8: transmit ? 1 : 3; default: nil }
    }
}
