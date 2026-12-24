// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import IOKit
import Susuwatari

/// A separate, presence-only scan. It never accepts a user probe, a saved capture,
/// a property value, the contents of a driver dictionary or a device name.
public struct InterfaceCoverage: Codable, Equatable, Sendable {
    public let family: String
    public let keys: [String]

    private static let fixed = Dictionary(grouping: InterfaceExplorer.defaultProbes, by: \.service)
        .mapValues { Set($0.map(\.key)) }
    private static let transports = ["CC", "USB2", "USB3", "CIO", "DisplayPort", "SD"]
    private static let platform: Set<String> = ["IOAccessoryManager", "AppleHDMIPortController", "AppleSDXCSlot",
                                                "AppleSmartBattery", "IOAccelerator"]
    private static let typeKeys = ["IOPort": "PortType", "IOPortTransportState": "TransportType", "IOPortFeature": "FeatureType"]

    package init?(family: String, keys: [String]) {
        guard !keys.isEmpty, keys.count <= 64, Set(keys).count == keys.count else { return nil }
        if family == "Platform" {
            guard Set(keys).isSubset(of: Self.platform) else { return nil }
        } else if Self.typeKeys[family] != nil {
            for key in keys {
                if family == "IOPortTransportState", Self.transports.contains(key) { continue }
                guard let code = UInt8(key), String(code) == key else { return nil }
            }
        } else {
            guard let allowed = Self.fixed[family], Set(keys).isSubset(of: allowed) else { return nil }
        }
        self.family = family
        self.keys = keys.sorted()
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let item = try Self(family: values.decode(String.self, forKey: .family),
                                  keys: values.decode([String].self, forKey: .keys)) else {
            throw DecodingError.dataCorruptedError(forKey: .keys, in: values, debugDescription: "Invalid probe set")
        }
        self = item
    }

    public static func scan() -> [Self] {
        var result: [Self] = []
        var services: [String] = []
        var complete = true
        // A missing service or an interrupted walk cannot be negative evidence for its fields.
        for (service, names) in fixed {
            guard let sets = RegistryEntry.collect(service, { entry -> Set<String>? in
                Set(names.filter { entry.property($0) != nil })
            }) else {
                if platform.contains(service) { complete = false }
                continue
            }
            if platform.contains(service), !sets.isEmpty { services.append(service) }
            let keys = sets.reduce(into: Set<String>()) { $0.formUnion($1) }
            if let group = Self(family: service, keys: Array(keys)) { result.append(group) }
        }
        if complete, let group = Self(family: "Platform", keys: services) { result.append(group) }
        // Scan the base classes too. New driver subclasses can report an unseen
        // numeric type without exposing an arbitrary class name or any user text.
        for (family, property) in typeKeys {
            guard let codes = RegistryEntry.collect(family, { entry -> String? in
                if family == "IOPort" {
                    guard entry.property("BuiltIn") as? Bool == true else { return nil }
                } else {
                    guard let root: Int = entry.integer("ParentBuiltInPortNumber"), root > 0 else { return nil }
                }
                if family == "IOPortTransportState",
                   let known = transports.first(where: { IOObjectConformsTo(entry.handle, family + $0) != 0 }) {
                    return known
                }
                guard let code: UInt8 = entry.integer(property) else { return nil }
                return String(code)
            }), let group = Self(family: family, keys: Array(Set(codes))) else { continue }
            result.append(group)
        }
        return result.sorted { $0.family < $1.family }
    }
}
