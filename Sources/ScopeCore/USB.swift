// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public struct USBDevice: Encodable, Sendable {
    public let vendorID: UInt16?
    public let productID: UInt16?
    public let deviceClass: UInt8?

    static func capture() -> [Self]? {
        RegistryEntry.collect("IOUSBHostDevice") { entry in
            Self(
                vendorID: entry.integer("idVendor"),
                productID: entry.integer("idProduct"),
                deviceClass: entry.integer("bDeviceClass")
            )
        }
    }

    public var vendorHex: String? { vendorID.map { String(format: "%04X", $0) } }
    public var productHex: String? { productID.map { String(format: "%04X", $0) } }
    public var classHex: String? { deviceClass.map { String(format: "%02X", $0) } }
}
