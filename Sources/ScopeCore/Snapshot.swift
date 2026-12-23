// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public struct Snapshot: Encodable, Sendable {
    public let capturedAt: Date
    public let macOS: String
    public let logicalCPUCount: Int
    public let physicalMemoryBytes: UInt64
    public let thermalState: String?
    public let power: Power?
    public let ports: [Port]?
    public let usbDevices: [USBDevice]?

    public static func capture() -> Self {
        let process = ProcessInfo.processInfo
        let version = process.operatingSystemVersion
        let thermal: String?
        switch process.thermalState {
        case .nominal: thermal = "Nominal"
        case .fair: thermal = "Fair"
        case .serious: thermal = "Serious"
        case .critical: thermal = "Critical"
        @unknown default: thermal = nil
        }
        return Self(
            capturedAt: Date(),
            macOS: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
            logicalCPUCount: process.processorCount,
            physicalMemoryBytes: process.physicalMemory,
            thermalState: thermal,
            power: Power.capture(),
            ports: Port.capture(),
            usbDevices: USBDevice.capture()
        )
    }

    public func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    public var memoryLabel: String {
        ByteCountFormatter.string(fromByteCount: Int64(physicalMemoryBytes), countStyle: .memory)
    }
}
