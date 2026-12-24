// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import CoreFoundation
import IOKit
import ScopeCore
import Susuwatari
import Calcifer
import Dango

public struct InterfaceProbe: Codable, Hashable, Sendable {
    public let service: String
    public let key: String
    public init(service: String, key: String) { self.service = service; self.key = key }
}

public enum InterfaceExplorer {
    /// Only these hardware classes may be queried; arbitrary registry dumps are never taken.
    public static let allowedServices = ["IOAccessoryManager", "IOPortTransportStateCC", "IOPortTransportStateUSB2",
        "IOPortTransportStateUSB3", "IOPortTransportStateCIO", "IOPortTransportStateDisplayPort",
        "AppleHDMIPortController", "AppleSDXCSlot", "IOPortTransportStateSD",
        "AppleSmartBattery", "IOBlockStorageDriver", "IOAccelerator", "IOUSBHostDevice"]
    public static let defaultProbes: [InterfaceProbe] = {
        let groups: [(String, [String])] = [
            ("IOAccessoryManager", ["BuiltIn", "PortNumber", "PortType", "ConnectionActive", "ConnectionCount",
                "Plug Event Count", "Error Count", "Reset Count", "Unexpected Disconnect Count", "Overcurrent Count",
                "PlugOrientation", "LDCM_LiquidDetected", "Pin Configuration"]),
            ("IOPortTransportStateCC", ["Active", "LaneCount", "MaxLaneCount", "Specification Revision"]),
            ("IOPortTransportStateUSB2", ["Active", "LaneCount", "MaxLaneCount"]),
            ("IOPortTransportStateUSB3", ["Active", "LaneCount", "MaxLaneCount"]),
            ("IOPortTransportStateCIO", ["Active", "LaneCount", "MaxLaneCount", "Tunneled"]),
            ("IOPortTransportStateDisplayPort", ["Active", "LaneCount", "MaxLaneCount", "SinkCount"]),
            ("AppleHDMIPortController", ["BuiltIn", "PortNumber", "ConnectionActive", "ConnectionCount",
                "HDMI_HPD", "HDMI_HPD-Debounced", "ConnectionActiveDurationS"]),
            ("AppleSDXCSlot", ["BuiltIn", "PortNumber", "ConnectionCount", "Card Present",
                "Host Supports UHS-II", "Bus Voltage", "AuthorizationPending"]),
            ("IOPortTransportStateSD", ["Active", "Speed Class", "Card Type", "TRM_TransportRestricted"]),
            ("AppleSmartBattery", ["Voltage", "Amperage", "InstantAmperage", "Temperature", "CycleCount",
                "CurrentCapacity", "MaxCapacity", "DesignCapacity", "ExternalConnected", "IsCharging",
                "FullyCharged", "PortControllerInfo"]),
            ("IOBlockStorageDriver", ["Statistics"]),
            ("IOAccelerator", ["PerformanceStatistics"]),
            ("IOUSBHostDevice", ["idVendor", "idProduct", "bDeviceClass", "bDeviceSubClass", "bDeviceProtocol",
                "bcdUSB", "bNumConfigurations", "Device Speed"])
        ]
        return groups.flatMap { service, keys in keys.map { InterfaceProbe(service: service, key: $0) } }
    }()

    // Scope a name to its driver. A user probe with the same spelling on another
    // service must not inherit the built-in meaning or contribute negative evidence.
    static let knownProperties: [InterfaceProbe: (meaning: String, unit: String?, evidence: String)] =
        Dictionary(uniqueKeysWithValues: defaultProbes.compactMap { probe in
            interpretation(service: probe.service, key: probe.key).map { (probe, $0) }
        })

    /// Call off the main actor. Handles and property objects never escape this call.
    public static func capture(snapshot: Snapshot, extraProbes: [InterfaceProbe] = []) throws -> InterfaceSnapshot {
        guard extraProbes.count <= 64 else { throw InterfaceError.invalid("Use at most 64 named probes.") }
        for probe in extraProbes {
            guard allowedServices.contains(probe.service), InterfacePrivacy.safeKey(probe.key),
                  !["BatteryData", "ChargerData", "IOPlatformExpertDevice", "IORegistryEntryID"].contains(probe.key),
                  !probe.key.isEmpty, !probe.key.contains("/"), !probe.key.contains("\\") else {
                throw InterfaceError.invalid("Use a permitted service and a nonidentifying named property.")
            }
        }
        var nodes: [InterfaceNode] = [], fields: [InterfaceField] = [], notices: [String] = []
        var absentProbes: [InterfaceProbe] = [], liveEntryIDs: [String: UInt64] = [:]
        let probes = Dictionary(grouping: Set(defaultProbes + extraProbes), by: \.service)
        for service in probes.keys.sorted() {
            var ordinal = 0
            let names = (probes[service] ?? []).sorted { $0.key < $1.key }
            var missing = Set(names.filter { knownProperties[$0] != nil })
            var truncated = false
            let firstNode = nodes.count, firstField = fields.count
            let result: [Bool]? = SibylRegistryEntry.collect(service) { entry in
                guard ordinal < 128 else { truncated = true; return nil }
                ordinal += 1
                let id = "registry." + service + "." + String(ordinal)
                var registryID: UInt64 = 0
                if IORegistryEntryGetRegistryEntryID(entry.handle, &registryID) == KERN_SUCCESS {
                    liveEntryIDs[id] = registryID
                }
                let className = registryClass(entry.handle)
                let ancestry = ancestors(entry.handle)
                nodes.append(.init(id: id, service: service, registryClass: className, ancestry: ancestry,
                                   scope: "Service instance \(ordinal); instance order is local to this capture"))
                for probe in names {
                    guard let property = entry.property(probe.key) else { continue }
                    missing.remove(probe)
                    append(property, key: probe.key, parent: nil, node: id, service: service, depth: 0, into: &fields)
                }
                return true
            }
            if result == nil {
                for node in nodes[firstNode...] { liveEntryIDs[node.id] = nil }
                nodes.removeSubrange(firstNode...)
                fields.removeSubrange(firstField...)
                notices.append(service + ": registry enumeration unavailable or changed during capture")
            } else if !truncated {
                absentProbes += names.filter { missing.contains($0) }
                if ordinal == 0 { notices.append(service + ": no matching service") }
            }
        }
        nodes.append(.init(id: "measurements", service: "MakkuroScope", registryClass: "Typed readings",
                           scope: "Existing collectors; units and missing values retained"))
        for metric in snapshot.metrics {
            let source: String
            if metric.id.hasPrefix("smc.") { source = "AppleSMC decoded numeric measurement" }
            else if metric.section == "Silicon" {
                source = metric.id.hasSuffix(".watts") ? "Calcifer IOReport energy-model interval estimate" : "Calcifer IOReport residency interval measurement"
            }
            else { source = "MakkuroScope typed measurement · " + metric.section }
            let inferredSensor = snapshot.sensors?.first { $0.id == metric.id }?.inferred == true
            fields.append(.init(id: "measurements." + metric.id, nodeID: "measurements", key: metric.id,
                                value: .numeric(metric.value), unit: metric.unit.rawValue, source: source,
                                meaning: metric.name, evidence: [.init(kind: inferredSensor ? .fieldName : .documented,
                                    detail: inferredSensor ? "Sensor family and unit follow the SMC key convention. The physical location remains unverified." :
                                        "Unit and interpretation from the existing typed collector; availability is preserved.",
                                    source: source, observedAt: snapshot.capturedAt)]))
        }
        // The IOEthernetInterface class also backs Wi-Fi and virtual interfaces.
        // Use the physical adapter selection from Susuwatari, without BSD names.
        for port in snapshot.ports ?? [] {
            guard let wired = port.ethernet else { continue }
            let id = "ethernet.\(port.number)"
            nodes.append(.init(id: id, service: "Ethernet", registryClass: "IOEthernetInterface",
                               scope: "Physical Ethernet adapter"))
            for (key, value, unit, meaning) in [
                ("maximumGbps", wired.hostMaximumGbps, "Gb/s", "Highest supported rate"),
                ("negotiatedGbps", wired.negotiatedGbps, "Gb/s", "Negotiated link speed"),
                ("mtuBytes", wired.mtuBytes.map(Double.init), "B", "MTU (bytes)"),
                ("usbAdapterMbps", port.usbUplink?.adapterMbps, "Mb/s", "Adapter USB link")
            ] {
                fields.append(.init(id: id + "." + key, nodeID: id, key: key, value: .numeric(value), unit: unit,
                                    source: "Susuwatari · Ethernet", meaning: meaning))
            }
        }
        if let topology = snapshot.topology {
            func visit(_ node: USBTopologyNode, position: String, parents: [String]) {
                let id = "topology." + position
                let klass = node.registryClass.isEmpty ? node.kind.rawValue : node.registryClass
                nodes.append(.init(id: id, service: "USB topology", registryClass: klass,
                                   ancestry: parents, scope: "Structural position " + position + "; device names and identifiers omitted"))
                for (key, value, unit, meaning) in [
                    ("speedMbps", node.speedMbps, "Mb/s", "Negotiated link speed"),
                    ("allocatedMilliamps", node.allocatedMilliamps.map(Double.init), "mA", "Reported power allocation"),
                    ("budgetMilliamps", node.budgetMilliamps.map(Double.init), "mA", "Reported awake power budget")
                ] {
                    fields.append(.init(id: id + "." + key, nodeID: id, key: key, value: .numeric(value), unit: unit,
                                        source: "Dango typed topology", meaning: meaning))
                }
                for (index, child) in node.children.enumerated() { visit(child, position: position + "." + String(index + 1), parents: parents + [klass]) }
            }
            for (index, node) in topology.nodes.enumerated() { visit(node, position: String(index + 1), parents: []) }
        }
        notices.append("Coverage: named properties on permitted services, numeric dictionary members, typed measurements and class ancestry. Unqueried properties are outside this capture.")
        notices.append("String contents, raw bytes, serial numbers, hardware identifiers, device names, network identifiers and registry paths are excluded.")
        var result = InterfaceSnapshot(capturedAt: snapshot.capturedAt, context: .current, nodes: nodes, fields: fields,
                                       notices: notices, absentProbes: absentProbes)
        result.liveEntryIDs = liveEntryIDs
        try result.validate()
        return result
    }

    private static func registryClass(_ handle: io_object_t) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        guard IOObjectGetClass(handle, &buffer) == KERN_SUCCESS else { return "Unknown class" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    private static func ancestors(_ entry: io_registry_entry_t) -> [String] {
        var result: [String] = [], current = entry
        var owned = false
        defer { if owned { IOObjectRelease(current) } }
        for _ in 0..<12 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 else { break }
            if owned { IOObjectRelease(current) }
            current = parent; owned = true
            result.append(registryClass(parent))
        }
        return result.reversed()
    }
    private static func append(_ raw: Any, key: String, parent: String?, node: String, service: String, depth: Int,
                               into fields: inout [InterfaceField]) {
        guard depth <= 6, fields.count < 18_000, InterfacePrivacy.safeKey(key) else { return }
        let value: InterfaceValue
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { value = .init(kind: .boolean, boolean: number.boolValue) }
            else {
                let type = String(cString: number.objCType)
                value = .init(kind: ["f", "d"].contains(type) ? .real : .integer, number: number.stringValue)
                guard value.numeric != nil else { return }
            }
        } else if let dictionary = raw as? [String: Any] {
            value = .init(kind: .dictionary, count: dictionary.keys.filter(InterfacePrivacy.safeKey).count)
        } else if let array = raw as? [Any] { value = .init(kind: .array, count: array.count) }
        else if let data = raw as? Data { value = .init(kind: .data, count: data.count) }
        else if raw is String { value = .init(kind: .string) }
        else { return }
        let known = knownProperties[InterfaceProbe(service: service, key: key)]
        fields.append(.init(id: node + "." + key, nodeID: node, key: key, parentKey: parent, value: value,
                            unit: known?.1, source: "IORegistry " + service, meaning: known?.0,
                            isCounter: Self.isCounter(service: service, key: key),
                            evidence: known.map { [.init(kind: .documented, detail: $0.2, source: "Named driver property")] } ?? []))
        if let dictionary = raw as? [String: Any] {
            for child in dictionary.keys.sorted().prefix(256) where InterfacePrivacy.safeKey(child) {
                append(dictionary[child]!, key: key + "." + child, parent: key, node: node, service: service, depth: depth + 1, into: &fields)
            }
        } else if let array = raw as? [Any] {
            for (index, child) in array.prefix(64).enumerated() {
                append(child, key: key + "." + String(index), parent: key, node: node, service: service, depth: depth + 1, into: &fields)
            }
        }
    }
    // A lane count and an allocated byte count are levels, not cumulative counters.
    static func isCounter(service: String, key: String) -> Bool {
        if service == "IOBlockStorageDriver", key.hasPrefix("Statistics.") {
            return ["Bytes", "Operations", "Errors", "Retries", "Latency Time", "Total Time"].contains {
                key.hasPrefix("Statistics." + $0 + " (")
            }
        }
        return ["ConnectionCount", "Plug Event Count", "Error Count", "Reset Count",
                "Unexpected Disconnect Count", "Overcurrent Count", "CycleCount"].contains(key)
    }

    private static func interpretation(service: String, key: String) -> (String, String?, String)? {
        let names: [String: (String, String?, String)] = [
            "ConnectionCount": ("Connection counter", "count", "Driver-reported connection counter; reset scope is undocumented."),
            "Error Count": ("Error counter", "count", "Driver-reported error counter; reset scope is undocumented."),
            "Reset Count": ("Reset counter", "count", "Driver-reported reset counter; reset scope is undocumented."),
            "Overcurrent Count": ("Overcurrent counter", "count", "Driver-reported overcurrent counter."),
            "CycleCount": ("Battery cycle count", "count", "AppleSmartBattery cycle count."),
            "LaneCount": ("Active lane count", "count", "Transport driver lane count."),
            "MaxLaneCount": ("Maximum lane count", "count", "Transport driver reported maximum lane count."),
            "HDMI_HPD": ("Hot-plug detect (HPD)", nil, "AppleHDMIPortController · HDMI_HPD"),
            "HDMI_HPD-Debounced": ("Debounced HPD", nil, "AppleHDMIPortController · HDMI_HPD-Debounced"),
            "ConnectionActiveDurationS": ("Connection duration", "s", "AppleHDMIPortController · ConnectionActiveDurationS"),
            "Card Present": ("Card present", nil, "AppleSDXCSlot · Card Present"),
            "Host Supports UHS-II": ("Reader supports UHS-II", nil, "AppleSDXCSlot · Host Supports UHS-II"),
            "Bus Voltage": ("Bus voltage (reported)", "mV", "AppleSDXCSlot · Bus Voltage"),
            "ConnectionActive": ("Connection active", nil, "Driver-reported boolean connection state.")
        ]
        if service == "AppleSmartBattery", key == "Voltage" { return ("Battery voltage", "mV", "AppleSmartBattery Voltage is reported in millivolts.") }
        if let item = names[key] { return item }
        // Scope these driver terms to the explicit (service, key) pairs above.
        // Do not guess scales for raw capacity, temperature or speed codes.
        let labels: [String: String] = [
            "BuiltIn": "Built-in", "PortNumber": "Port number", "PortType": "Port type code",
            "Plug Event Count": "Plug events (reported total)", "Unexpected Disconnect Count": "Unexpected disconnects",
            "PlugOrientation": "Orientation", "LDCM_LiquidDetected": "Liquid detected",
            "Pin Configuration": "Pin configuration", "Active": "Active", "Tunneled": "Tunneled",
            "Specification Revision": "Specification revision", "SinkCount": "Display sinks",
            "AuthorizationPending": "Authorization pending", "Speed Class": "Speed class code",
            "Card Type": "Card type code", "TRM_TransportRestricted": "Transport restricted",
            "Amperage": "Amperage", "InstantAmperage": "Instantaneous battery current",
            "Temperature": "Battery temperature", "CurrentCapacity": "Remaining capacity",
            "MaxCapacity": "Full charge capacity", "DesignCapacity": "Design capacity",
            "ExternalConnected": "External supply connected", "IsCharging": "Charging", "FullyCharged": "Fully charged",
            "PortControllerInfo": "Port controller information", "Statistics": "Storage counters",
            "PerformanceStatistics": "Accelerator statistics", "idVendor": "Vendor ID",
            "idProduct": "Product ID", "bDeviceClass": "Device class", "bDeviceSubClass": "Device subclass",
            "bDeviceProtocol": "Protocol", "bcdUSB": "USB revision (BCD)", "bNumConfigurations": "USB configuration count",
            "Device Speed": "USB speed code"
        ]
        let unit: String? = switch key {
        case "Amperage", "InstantAmperage": "mA"
        case "Plug Event Count", "Unexpected Disconnect Count", "SinkCount", "bNumConfigurations": "count"
        default: nil
        }
        return labels[key].map { ($0, unit, service + " · " + key) }
    }
}

private struct SibylRegistryEntry {
    let handle: io_registry_entry_t
    func property(_ key: String) -> AnyObject? {
        IORegistryEntryCreateCFProperty(handle, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
    static func collect<T>(_ service: String, _ transform: (Self) -> T?) -> [T]? {
        guard let matching = IOServiceMatching(service) else { return nil }
        var iterator: io_iterator_t = 0
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard status == KERN_SUCCESS, iterator != 0 else { return status == KERN_SUCCESS ? [] : nil }
        defer { IOObjectRelease(iterator) }
        var result: [T] = []
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }
            if let value = transform(Self(handle: entry)) { result.append(value) }
        }
        return IOIteratorIsValid(iterator) != 0 ? result : nil
    }
}
