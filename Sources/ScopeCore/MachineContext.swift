// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation

/// A hardware family and OS build, never a unique host identifier.
public struct MachineContext: Codable, Hashable, Sendable {
    public let model: String?
    public let chip: String?
    public let osVersion: String
    public let build: String?

    public init(model: String?, chip: String?, osVersion: String, build: String?) {
        self.model = model
        self.chip = chip
        self.osVersion = osVersion
        self.build = build
    }

    public static let current: Self = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return Self(model: read("hw.model"), chip: read("machdep.cpu.brand_string"),
                    osVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
                    build: read("kern.osversion"))
    }()

    private static func read(_ name: String) -> String? {
        var bytes = [CChar](repeating: 0, count: 256)
        var size = bytes.count
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0, size > 1, size <= bytes.count else { return nil }
        return String(bytes: bytes.prefix(size).prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8)
    }
}
