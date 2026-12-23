// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Darwin
import Foundation

public struct DisplayModeInfo: Encodable, Sendable {
    public let width: Int
    public let height: Int
    public let logicalWidth: Int
    public let logicalHeight: Int
    public let refreshHz: Double?

    init(_ mode: CGDisplayMode) {
        width = mode.pixelWidth
        height = mode.pixelHeight
        logicalWidth = mode.width
        logicalHeight = mode.height
        refreshHz = mode.refreshRate.isFinite && mode.refreshRate > 0 ? mode.refreshRate : nil
    }

    public var label: String {
        let rate = refreshHz.map { String(format: " · %.2f Hz", $0) } ?? ""
        return "\(width) × \(height)\(rate)"
    }
}

public struct DisplayRoute: Encodable, Sendable {
    public let port: String?
    public let tunneled: Bool?
    public let branch: String?
    public let downstreamType: String?
    public let product: String?
    public let rate: String?
    public let lanes: Int?
    public let maximumLanes: Int?
    public let sinks: Int?
    public let driverStatus: String?

    public var path: String {
        var segments = [port ?? "Unknown port"]
        if let tunneled { segments.append(tunneled ? "DP tunnel" : "DisplayPort") }
        segments.append(contentsOf: [branch, downstreamType, product].compactMap { $0 })
        return segments.joined(separator: " → ")
    }

    public var fields: [HardwareField] {
        var result: [HardwareField] = [
            .init("Connection path", path),
            .init("Link rate per lane", rate),
            .init("Active lanes", lanes.map(String.init)),
            .init("Maximum lanes", maximumLanes.map(String.init)),
            .init("Display sinks", sinks.map(String.init)),
            .init("Driver", driverStatus)
        ]
        if let lanes, let maximumLanes, lanes < maximumLanes {
            result.append(.init("Lane limit", "Using \(lanes) of \(maximumLanes) available lanes"))
        }
        return result
    }
}

public struct DisplayPanel: Encodable, Sendable {
    public let title: String
    public let builtIn: Bool
    public let main: Bool
    public let mode: DisplayModeInfo?
    public let largestMode: DisplayModeInfo?
    public let maximumHzAtCurrentSize: Double?
    public let referencePeakHDRNits: Double?
    public let hdrEnabled: Bool?
    public let hdrSupported: Bool?
    public let dscEnabled: Bool?
    public let dscRequiredColorModes: Int?
    public let unsafeColorModes: Int?
    public let route: DisplayRoute?

    public var section: HardwareSection {
        let flag: (Bool) -> String = { $0 ? "Enabled" : "Disabled" }
        var rows: [HardwareField] = [
            .init("Current pixel mode", mode?.label),
            .init("Logical size", mode.map { "\($0.logicalWidth) × \($0.logicalHeight)" }),
            .init("Refresh", mode?.refreshHz.map { String(format: "%.2f Hz", $0) }),
            .init("Largest listed mode", largestMode?.label),
            .init("Maximum listed at this size", maximumHzAtCurrentSize.map { String(format: "%.2f Hz", $0) }),
            .init("HDR output mode", builtIn ? "Managed by macOS" : hdrEnabled.map(flag)),
            .init("HDR capability", hdrSupported.map { $0 ? "Supported" : "Unsupported" }),
            .init("Reference HDR peak", referencePeakHDRNits.map { String(format: "%.0f nits", $0) }),
            .init("Display Stream Compression", dscEnabled.map(flag)),
            .init("Color modes requiring DSC", dscRequiredColorModes.map(String.init)),
            .init("Color modes marked unsafe", unsafeColorModes.map(String.init))
        ]
        if let route {
            rows += route.fields
        } else {
            rows.append(.init("Connection path", builtIn ? "Internal" : nil))
        }
        return .init(title + (main ? " · Main" : ""), rows)
    }
}

/// Identifiers stay in the join and never enter a snapshot or export.
struct PanelKey: Equatable {
    let vendor: UInt32
    let model: UInt32
    let serial: UInt32?

    init?(vendor: UInt32, model: UInt32, serial: UInt32?) {
        guard vendor > 0, model > 0 else { return nil }
        self.vendor = vendor
        self.model = model
        self.serial = serial.flatMap { $0 == 0 || $0 == UInt32.max ? nil : $0 }
    }

    init?(edid: Data?) {
        guard let edid, edid.count >= 128 else { return nil }
        let bytes = Array(edid.prefix(128))
        guard bytes.starts(with: [0, 255, 255, 255, 255, 255, 255, 0]),
              bytes.reduce(UInt8(0), &+) == 0 else { return nil }
        let serial = bytes[12..<16].reversed().reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        self.init(vendor: UInt32(bytes[8]) << 8 | UInt32(bytes[9]),
                  model: UInt32(bytes[11]) << 8 | UInt32(bytes[10]), serial: serial)
    }

    func matches(_ other: Self?) -> Bool {
        guard let other, vendor == other.vendor, model == other.model else { return false }
        if let serial, let theirs = other.serial { return serial == theirs }
        return true
    }

    /// Check both directions. Two identical sinks must never inherit one route.
    func uniqueMatch(in candidates: [Self?], among screens: [Self?]) -> Int? {
        let indices = candidates.indices.filter { matches(candidates[$0]) }
        guard indices.count == 1, let index = indices.first, let key = candidates[index],
              screens.filter({ key.matches($0) }).count == 1 else { return nil }
        return index
    }
}

private struct Framebuffer {
    let key: PanelKey?
    let internalPanel: Bool
    let dsc: Bool?
    let required: Int?
    let unsafe: Int?

    static func read(_ entry: RegistryEntry) -> Self? {
        guard let mode: Int = entry.integer("DPTimingModeId"),
              let display = entry.property("DisplayAttributes") as? [String: Any],
              let attributes = display["ProductAttributes"] as? [String: Any] else { return nil }
        let key = PanelKey(vendor: attributes["LegacyManufacturerID"] as? UInt32 ?? 0,
                           model: attributes["ProductID"] as? UInt32 ?? 0,
                           serial: attributes["SerialNumber"] as? UInt32)
        let timings = entry.property("TimingElements") as? [[String: Any]]
        let matching = timings?.filter { $0["ID"] as? Int == mode }
        let timing = matching?.count == 1 ? matching?.first : nil
        let isInternal = entry.property("external") as? Bool == false ||
            (entry.property("external") == nil && entry.property("Panel_ID") != nil)
        return Self(key: key, internalPanel: isInternal,
                    dsc: entry.property("DSCState") as? Bool,
                    required: (timing?["DSCRequiredColorElementIDs"] as? [Int])?.count,
                    unsafe: (timing?["UnsafeColorElementIDs"] as? [Int])?.count)
    }
}

public struct DisplayInventory: Encodable, Sendable {
    public let screens: [DisplayPanel]?
    public let unassignedRoutes: [DisplayRoute]?

    public var sections: [HardwareSection] {
        (screens?.map(\.section) ?? []) + (unassignedRoutes?.map {
            HardwareSection("Unmatched DisplayPort link", $0.fields)
        } ?? [])
    }

    private static func readRoute(_ entry: RegistryEntry) -> (PanelKey?, DisplayRoute)? {
        guard entry.property("Active") as? Bool == true else { return nil }
        func text(_ key: String) -> String? {
            guard let s = entry.property(key) as? String, !s.isEmpty else { return nil }
            return s
        }
        let port = text("ParentBuiltInPortTypeDescription").flatMap { kind -> String? in
            guard let number: Int = entry.integer("ParentBuiltInPortNumber") else { return nil }
            return "\(kind) \(number)"
        }
        let route = DisplayRoute(
            port: port, tunneled: entry.property("Tunneled") as? Bool,
            branch: text("BranchDeviceID"), downstreamType: text("DFP Type Description"),
            product: text("ProductName"), rate: text("LinkRateDescription"),
            lanes: entry.integer("LaneCount"), maximumLanes: entry.integer("MaxLaneCount"),
            sinks: entry.integer("SinkCount"), driverStatus: text("DriverStatusDescription")
        )
        return (PanelKey(edid: entry.property("EDID") as? Data), route)
    }

    package static func capture() -> Self {
        let routes = RegistryEntry.collect("IOPortTransportStateDisplayPort", readRoute)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
            return Self(screens: nil, unassignedRoutes: routes?.map(\.1))
        }
        var buffer = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &buffer, &count) == .success else {
            return Self(screens: nil, unassignedRoutes: routes?.map(\.1))
        }
        let ids = Array(buffer.prefix(Int(count)))
        let externalKeys = ids.map { id -> PanelKey? in
            guard CGDisplayIsBuiltin(id) == 0 else { return nil }
            return PanelKey(vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
                            serial: CGDisplaySerialNumber(id))
        }
        let frames = RegistryEntry.collect("IOMobileFramebufferShim", Framebuffer.read) ?? []
        let internals = frames.filter(\.internalPanel)
        let externals = frames.filter { !$0.internalPanel }
        var assigned: Set<Int> = []
        let library = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY | RTLD_LOCAL)
        defer { if let library { dlclose(library) } }
        func query(_ name: String, _ id: CGDirectDisplayID) -> Bool? {
            guard let library, let symbol = dlsym(library, name) else { return nil }
            typealias ReadFlag = @convention(c) (UInt32) -> UInt8
            return unsafeBitCast(symbol, to: ReadFlag.self)(id) != 0
        }

        // Internal XDR panels do not use the external HDR switch.
        func referencePeak(_ id: CGDirectDisplayID) -> Double? {
            guard let library, let symbol = dlsym(library, "CoreDisplay_DisplayCreateInfoDictionary") else { return nil }
            typealias ReadInfo = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
            guard let info = unsafeBitCast(symbol, to: ReadInfo.self)(id)?.takeRetainedValue() as? [String: Any],
                  let peak = info["ReferencePeakHDRLuminance"] as? Double, peak.isFinite, peak > 0 else { return nil }
            return peak
        }

        let panels = ids.enumerated().map { index, id -> DisplayPanel in
            let builtIn = CGDisplayIsBuiltin(id) != 0
            let key = externalKeys[index]
            let routeIndex = key?.uniqueMatch(in: routes?.map(\.0) ?? [], among: externalKeys)
            if let routeIndex { assigned.insert(routeIndex) }
            let route = routeIndex.flatMap { routes?[$0].1 }
            let frame: Framebuffer?
            if builtIn {
                frame = internals.count == 1 && ids.filter({ CGDisplayIsBuiltin($0) != 0 }).count == 1
                    ? internals.first : nil
            } else {
                frame = key?.uniqueMatch(in: externals.map(\.key), among: externalKeys).map { externals[$0] }
            }
            let peak = referencePeak(id)
            let current = CGDisplayCopyDisplayMode(id).map(DisplayModeInfo.init)
            let modes = (CGDisplayCopyAllDisplayModes(id, nil) as? [CGDisplayMode])?
                .filter { $0.isUsableForDesktopGUI() }.map(DisplayModeInfo.init) ?? []
            let largest = modes.max {
                ($0.width * $0.height, $0.refreshHz ?? 0) < ($1.width * $1.height, $1.refreshHz ?? 0)
            }
            let maximum = modes.filter { $0.width == current?.width && $0.height == current?.height }
                .compactMap(\.refreshHz).max()
            return DisplayPanel(
                title: builtIn ? "Built-in display" : route?.product ?? "Display \(index + 1)",
                builtIn: builtIn, main: CGDisplayIsMain(id) != 0,
                mode: current, largestMode: largest, maximumHzAtCurrentSize: maximum,
                referencePeakHDRNits: peak,
                hdrEnabled: builtIn ? nil : query("CoreDisplay_Display_IsHDRModeEnabled", id),
                hdrSupported: builtIn ? peak.map { _ in true } : query("CoreDisplay_Display_SupportsHDRMode", id),
                dscEnabled: frame?.dsc, dscRequiredColorModes: frame?.required,
                unsafeColorModes: frame?.unsafe, route: route
            )
        }
        let remainder = routes?.enumerated().compactMap { assigned.contains($0.offset) ? nil : $0.element.1 }
        return Self(screens: panels, unassignedRoutes: remainder)
    }
}
