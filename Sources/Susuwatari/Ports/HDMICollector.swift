// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// The controller owns the external socket. Its DisplayPort child describes
/// the Mac's internal link, which has a separate hot-plug and driver state.
public struct HDMIInspection: Encodable, Sendable {
    public let hotPlugDetected: Bool?
    public let debouncedHotPlug: Bool?
    public let connectionDurationSeconds: UInt64?
    public let supportedTransports: [String]?
    public let bridge: DisplayRoute?

    public var sections: [HardwareSection] {
        var sections = [HardwareSection("Built-in HDMI output", [
            .init("Hot-plug detect (HPD)", portYes(hotPlugDetected)),
            .init("Debounced HPD", portYes(debouncedHotPlug)),
            .init("Connection duration", connectionDurationSeconds.map { "\($0) s" }),
            .init("Controller transports", supportedTransports?.joined(separator: ", "))
        ])]
        if let bridge {
            let rows = bridge.active == true && bridge.sinks != 0 ? bridge.fields : bridge.linkFields
            sections.append(.init("Internal DP bridge", [.init("Active", portYes(bridge.active))] + rows))
        }
        return sections
    }
}

enum HDMICollector {
    static func capture() -> [Port]? {
        guard let controllers = RegistryEntry.collect("AppleHDMIPortController", { entry in
            var properties: [String: Any] = [:]
            for key in ["BuiltIn", "PortTypeDescription", "PortType", "PortNumber", "ConnectionActive",
                        "HDMI_HPD", "HDMI_HPD-Debounced", "ConnectionCount", "ConnectionActiveDurationS",
                        "TransportsSupported", "TransportsActive", "ConnectionUUID"] {
                properties[key] = entry.property(key)
            }
            return properties
        }) else { return nil }
        guard !controllers.isEmpty else { return [] }
        let bridges = RegistryEntry.collect("IOPortTransportStateDisplayPort") { entry in
            DisplayInventory.readRoute(entry, builtInHDMIOnly: true)?.1
        }
        return ports(controllers, bridges: bridges ?? [])
    }

    static func ports(_ controllers: [[String: Any]], bridges: [DisplayRoute]) -> [Port] {
        let ports = controllers.compactMap { properties -> Port? in
            let type = PortValue.int(properties["PortType"])
            let name = PortValue.text(properties["PortTypeDescription"])
            guard PortValue.bool(properties["BuiltIn"]) == true,
                  (type == 6 || name == "HDMI"), type == nil || type == 6, name == nil || name == "HDMI",
                  let number = PortValue.int(properties["PortNumber"]), number > 0 else { return nil }
            let matches = bridges.filter { $0.hdmiSource == .builtIn && $0.port == "HDMI \(number)" }
            let inspection = HDMIInspection(
                hotPlugDetected: PortValue.bool(properties["HDMI_HPD"]),
                debouncedHotPlug: PortValue.bool(properties["HDMI_HPD-Debounced"]),
                connectionDurationSeconds: PortValue.uint(properties["ConnectionActiveDurationS"]),
                supportedTransports: properties["TransportsSupported"] as? [String],
                bridge: matches.count == 1 ? matches.first : nil
            )
            return Port(kind: .hdmi, number: number, connected: PortValue.bool(properties["ConnectionActive"]),
                        activeTransports: properties["TransportsActive"] as? [String],
                        connectionCount: PortValue.uint(properties["ConnectionCount"]), overcurrentCount: nil,
                        sessionKey: PortCableDecoder.sessionKey(properties["ConnectionUUID"]), hdmi: inspection)
        }
        return Dictionary(grouping: ports, by: \.number).values.compactMap { $0.count == 1 ? $0.first : nil }
            .sorted { $0.number < $1.number }
    }
}
