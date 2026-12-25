// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import IOKit

/// Registry IDs exist only during this read. They are never public/exported identifiers.
enum PortThunderbolt {
    struct Router {
        let rootID: UInt64
        let registryID: UInt64
        let route: UInt64
        let upstream: Int?
    }
    struct Adapter {
        let router: Router
        let number: Int
        let dual: Int?
        let socket: Int?
        let properties: [String: Any]
    }
    struct Physical {
        let host: Adapter
        let partner: Adapter?
        let pairedAdapter: Int?
    }
    private static let keys = ["Socket ID", "Dual-Link Port", "Current Link Width", "Current Link Speed",
                               "Supported Link Width", "Supported Link Speed", "Target Link Width", "Target Link Speed"]
    static func capture() -> [PortIdentity: Physical] {
        let adapters: [Adapter] = RegistryEntry.collect("IOThunderboltPort") { entry in
            readAdapter(property: entry.property, router: { router(of: entry.handle) })
        } ?? []
        return associate(adapters)
    }

    static func readAdapter(property: (String) -> Any?, router: () -> Router?) -> Adapter? {
        // Only physical lane adapters need a parent walk and link registers.
        guard PortValue.int(property("Adapter Type")) == 1,
              let number = PortValue.int(property("Port Number")),
              let router = router() else { return nil }
        var p: [String: Any] = [:]
        for key in keys { if let value = property(key) { p[key] = value } }
        return Adapter(router: router, number: number, dual: PortValue.int(p["Dual-Link Port"]),
                       socket: PortValue.text(p["Socket ID"]).flatMap(Int.init), properties: p)
    }

    static func associate(_ adapters: [Adapter]) -> [PortIdentity: Physical] {
        let hosts = adapters.filter { $0.router.route == 0 && ($0.socket ?? 0) > 0 }
        let grouped = Dictionary(grouping: hosts, by: { PortIdentity(kind: .usbC, number: $0.socket!) })
        var result: [PortIdentity: Physical] = [:]
        for (identity, rows) in grouped {
            guard let first = rows.first, Set(rows.map { $0.router.registryID }).count == 1,
                  rows.count == 1 || (rows.count == 2 && rows[0].number != rows[1].number && rows[0].dual == rows[1].number && rows[1].dual == rows[0].number) else { continue }
            // A direct route is exactly one byte; its outgoing port is the root adapter.
            let peers = adapters.filter { candidate in
                candidate.router.rootID == first.router.rootID && candidate.router.route > 0 && candidate.router.route <= 0xFF &&
                rows.contains(where: { host in UInt64(host.number) == candidate.router.route }) && candidate.router.upstream == candidate.number
            }
            let peer = peers.count == 1 ? peers[0] : nil
            guard let host = peer.flatMap({ p in rows.first { UInt64($0.number) == p.router.route } }) ?? selectHost(rows) else { continue }
            result[identity] = Physical(host: host, partner: peer, pairedAdapter: rows.count == 2 ? host.dual : nil)
        }
        return result
    }
    static func selectHost(_ rows: [Adapter]) -> Adapter? {
        guard !rows.isEmpty, Set(rows.map { $0.router.registryID }).count == 1 else { return nil }
        if rows.count == 1 { return rows[0] }
        guard rows.count == 2, rows[0].number != rows[1].number,
              rows[0].dual == rows[1].number, rows[1].dual == rows[0].number else { return nil }
        // Both belong to the same physical pair. Never sum their bandwidth.
        let comparable = ["Current Link Width", "Current Link Speed", "Supported Link Width", "Supported Link Speed"]
        if comparable.allSatisfy({ PortValue.int(rows[0].properties[$0]) == PortValue.int(rows[1].properties[$0]) }) {
            return rows.min { $0.number < $1.number }
        }
        let trained = rows.filter { (PortValue.int($0.properties["Current Link Width"]) ?? 0) > 0 }
        return trained.count == 1 ? trained[0] : nil
    }
    private static func router(of entry: io_registry_entry_t) -> Router? {
        var cursor = entry; IOObjectRetain(cursor)
        defer { IOObjectRelease(cursor) }
        var nearest: (UInt64, UInt64, Int?)?
        for _ in 0..<20 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(cursor, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            IOObjectRelease(cursor); cursor = parent
            guard IOObjectConformsTo(cursor, "IOThunderboltSwitch") != 0,
                  let raw = IORegistryEntryCreateCFProperty(cursor, "Route String" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let route = PortValue.uint(raw) else { continue }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(cursor, &id) == KERN_SUCCESS else { return nil }
            if nearest == nil {
                let up = IORegistryEntryCreateCFProperty(cursor, "Upstream Port Number" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                nearest = (id, route, PortValue.int(up))
            }
            if route == 0, let nearest { return Router(rootID: id, registryID: nearest.0, route: nearest.1, upstream: nearest.2) }
        }
        return nil
    }
    static func maximum(_ p: [String: Any]) -> Double? {
        guard let mask = PortValue.int(p["Supported Link Speed"]), let code = [2, 4, 8].first(where: { mask & $0 != 0 }),
              let lanes = PortCollector.thunderboltLanes(PortValue.int(p["Supported Link Width"]), transmit: true), lanes > 0 else { return nil }
        return PortCollector.thunderboltRate(code: code, lanes: lanes)
    }
    static func link(_ physical: Physical, cable: PortCable?, connected: Bool?, cioActive: Bool?) -> PortLink {
        let p = physical.host.properties
        let speed = PortValue.int(p["Current Link Speed"]), width = PortValue.int(p["Current Link Width"])
        let tx = PortCollector.thunderboltLanes(width, transmit: true), rx = PortCollector.thunderboltLanes(width, transmit: false)
        let isProvenConnection = connected == true && (cioActive == true || physical.partner != nil)
        let trained = speed.flatMap { s in tx.map { s > 0 && $0 > 0 } }
        let active: Bool? = connected == false || cioActive == false ? false : isProvenConnection ? trained : nil
        var link = PortLink(protocolName: "Thunderbolt physical link", active: active,
            negotiatedGbps: active == true ? PortCollector.thunderboltRate(code: speed, lanes: tx) : nil,
            hostMaximumGbps: maximum(p), cableMaximumGbps: cable?.maxDataGbps,
            partnerMaximumGbps: physical.partner.flatMap { maximum($0.properties) }, lanes: active == true ? tx : nil, restricted: nil,
            details: [HardwareField("Root adapter", String(physical.host.number)),
                HardwareField("Paired adapter", physical.pairedAdapter.map(String.init)),
                HardwareField("Partner upstream adapter", physical.partner.map { String($0.number) }),
                HardwareField("Link speed register", speed.map(String.init)), HardwareField("Link width register", width.map(String.init)),
                HardwareField("Target speed eligibility mask", PortValue.scalar(p["Target Link Speed"])),
                HardwareField("Target width register", PortValue.scalar(p["Target Link Width"])),
                HardwareField("Host capability convention", "Symmetric signaling bandwidth; asymmetric mode can provide more in one direction")])
        link.receiveGbps = active == true ? PortCollector.thunderboltRate(code: speed, lanes: rx) : nil
        link.receiveLanes = active == true ? rx : nil
        if isProvenConnection && cioActive != false && trained == false {
            link.diagnosis = "Link negotiation unresolved"
            link.evidence = ["A connected Thunderbolt route is present, but no trained lanes are reported; a single snapshot cannot distinguish transition from failure."]
        }
        if tx == rx { PortLinkDiagnosis.assess(&link) }
        else if active == true { link.evidence.append("Asymmetric signaling is active; symmetric declarations are not compared as directional limits.") }
        return link
    }
}

enum PortLinkDiagnosis {
    static func assess(_ link: inout PortLink) {
        if link.restricted == true {
            link.diagnosis = "Data transport blocked"
            link.evidence.append("The controller reports a transport restriction.")
            return
        }
        guard link.active == true, let negotiated = link.negotiatedGbps, negotiated > 0 else { return }
        let values = [("host", link.hostMaximumGbps), ("cable", link.cableMaximumGbps), ("partner", link.partnerMaximumGbps)]
        let known = values.compactMap { name, value -> (String, Double)? in value.map { (name, $0) } }
        if let minimum = known.map(\.1).min(), negotiated > minimum {
            link.diagnosis = "Operating rate exceeds a reported declaration"
            link.evidence.append("The link operates at \(negotiated) Gb/s while a declaration is \(minimum) Gb/s; capability scope or firmware reporting may differ.")
        } else if known.count == 3, let common = known.map(\.1).min(), negotiated < common {
            link.diagnosis = "Negotiated below the common declared limit"
            link.evidence.append("Host, cable and partner each declare more than \(negotiated) Gb/s; the limiting component is not established.")
        } else if let minimum = known.map(\.1).min(), let maximum = known.map(\.1).max(), minimum < maximum {
            let names = known.filter { $0.1 == minimum }.map(\.0).joined(separator: " / ")
            link.diagnosis = "Declared capability limit"
            link.evidence.append("The \(names) declaration limits the known path to \(minimum) Gb/s. Missing declarations remain unknown.")
        } else if let host = link.hostMaximumGbps, negotiated < host {
            link.diagnosis = "Below host capability; cause unresolved"
            link.evidence.append("The negotiated rate is \(negotiated) Gb/s and host capability is \(host) Gb/s; partner or cable limits may explain the difference.")
        }
    }
}
