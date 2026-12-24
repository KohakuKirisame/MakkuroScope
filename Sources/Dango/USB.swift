// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public struct USBDevice: Encodable, Equatable, Sendable {
    public let vendorID: UInt16?
    public let productID: UInt16?
    public let deviceClass: UInt8?

    public var vendorHex: String? { vendorID.map { String(format: "%04X", $0) } }
    public var productHex: String? { productID.map { String(format: "%04X", $0) } }
    public var classHex: String? { deviceClass.map { String(format: "%02X", $0) } }
}
