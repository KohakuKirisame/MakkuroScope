// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Susuwatari

private func hdmiEDID(_ blocks: [UInt8], serial: UInt8 = 81) -> Data {
    var bytes = [UInt8](repeating: 0, count: 256)
    bytes[0...12] = [0, 255, 255, 255, 255, 255, 255, 0, 0x12, 0x34, 0x56, 0x78, serial]
    bytes[126] = 1
    bytes[127] = 0 &- bytes[..<127].reduce(UInt8(0), &+)
    bytes[128...130] = [2, 3, UInt8(blocks.count + 4)]
    bytes.replaceSubrange(132..<(132 + blocks.count), with: blocks)
    bytes[255] = 0 &- bytes[128..<255].reduce(UInt8(0), &+)
    return Data(bytes)
}

private let legacyBlock: [UInt8] = [0x67, 3, 0x0C, 0, 0, 0, 0, 60]
private let forumBlock: [UInt8] = [0x6B, 0xD8, 0x5D, 0xC4, 1, 120, 0x80, 0x60, 0, 0, 0, 0x80]

@Test func hdmiControllerReportsAttachmentIndependentlyOfBridge() throws {
    var controller: [String: Any] = [
        "BuiltIn": true, "PortTypeDescription": "HDMI", "PortType": 6, "PortNumber": 2, "HDMIPortID": 0,
        "ConnectionActive": false, "HDMI_HPD": false, "HDMI_HPD-Debounced": 0,
        "ConnectionCount": 0, "ConnectionActiveDurationS": 0, "TransportsActive": [String]()
    ]
    let (key, bridge) = DisplayInventory.decodeRoute([
        "ParentBuiltInPortType": 6, "ParentBuiltInPortNumber": 2,
        "Active": true, "LaneCount": 4, "LinkRateDescription": "8.1 Gb/s", "SinkCount": 0,
        "EDID": hdmiEDID(legacyBlock), "ProductName": "Stale"
    ])
    #expect(key == nil && bridge.hdmiSink == nil && bridge.product == nil)
    let port = try #require(HDMICollector.ports([controller], bridges: [bridge]).first)
    #expect(port.id == "HDMI 2")
    #expect(port.connected == false && port.connectionCount == 0)
    #expect(port.hdmi?.hotPlugDetected == false && port.hdmi?.debouncedHotPlug == false)
    #expect(port.hdmi?.connectionDurationSeconds == 0 && port.hdmi?.bridge?.active == true)
    #expect(port.links.isEmpty && port.cable == nil)
    #expect(DisplayInventory(screens: [], unassignedRoutes: [bridge]).hdmiCableSections.isEmpty)
    controller["ConnectionActive"] = nil
    controller["HDMI_HPD-Debounced"] = 2
    let missing = try #require(HDMICollector.ports([controller], bridges: [bridge, bridge]).first)
    #expect(missing.connected == nil && missing.hdmi?.debouncedHotPlug == nil && missing.hdmi?.bridge == nil)
    #expect(HDMICollector.ports([controller, controller], bridges: []).isEmpty)
    controller["PortType"] = 2
    #expect(HDMICollector.ports([controller], bridges: []).isEmpty)
}

@Test func hdmiBridgeDoesNotLeakEDIDOrReportCableRates() throws {
    let edid = hdmiEDID(legacyBlock + forumBlock)
    let (key, route) = DisplayInventory.decodeRoute([
        "Active": true, "ParentPortTypeDescription": "HDMI", "ParentPortNumber": 2,
        "LinkRateDescription": "8.1 Gb/s", "LaneCount": 4, "Metadata": [
            "EDID": edid, "BranchDeviceID": "Bridge", "ProductName": "Screen",
            "DFP Type Description": "HDMI", "SerialNumber": "hidden-serial"
        ] as [String: Any]
    ])
    #expect(key == PanelKey(vendor: 0x1234, model: 0x7856, serial: 81))
    #expect(route.hdmiSource == .builtIn)
    #expect(route.path == "Internal DP bridge → Bridge → HDMI 2 → Screen")
    #expect(route.fields.contains(.init("HDMI signaling rate", nil)))
    #expect(route.fields.contains(.init("HDMI cable rating", nil)))
    #expect(route.fields.contains(.init("DP link rate per lane", "8.1 Gb/s")))
    let sink = try #require(route.hdmiSink)
    #expect(sink.maximumTMDSClockMHz == 300 && sink.maximumTMDSCharacterRateMHz == 600)
    #expect(sink.maximumFRLGbps == 48 && sink.supportsSCDC == true && sink.supportsDSC == true)
    let json = String(decoding: try JSONEncoder().encode(route), as: UTF8.self)
    #expect(!json.contains(edid.base64EncodedString()))
    #expect(!json.lowercased().contains("serial") && !json.contains("vendor") && !json.contains("model"))
}

@Test func downstreamHDMIRequiresExplicitOutputEvidence() throws {
    var properties: [String: Any] = [
        "Active": true, "Tunneled": true, "ParentBuiltInPortTypeDescription": "USB-C",
        "ParentBuiltInPortNumber": 1, "ParentPortTypeDescription": "HDMI", "ParentPortNumber": 2,
        "EDID": hdmiEDID(legacyBlock), "Metadata": ["DFP Type Description": "HDMI"]
    ]
    let (key, route) = DisplayInventory.decodeRoute(properties)
    #expect(route.port == "USB-C 1" && route.hdmiSource == .downstream)
    #expect(route.path == "USB-C 1 → DP tunnel → HDMI")
    #expect(key?.uniqueMatch(in: [key], among: [key, key]) == nil)
    let inventory = DisplayInventory(screens: [], unassignedRoutes: [route])
    let section = try #require(inventory.hdmiCableSections.first)
    #expect(section.title == "Unmatched HDMI link")
    #expect(!section.rows.contains { $0.label == "Current pixel mode" })
    properties["DFP Type Description"] = "DP"
    #expect(!DisplayInventory.decodeRoute(properties).1.isHDMI)
    properties["Metadata"] = nil
    #expect(!DisplayInventory.decodeRoute(properties).1.isHDMI)
    properties["Metadata"] = ["EDID": hdmiEDID(legacyBlock, serial: 96)]
    #expect(DisplayInventory.decodeRoute(properties).0 == nil)
}

@Test func hdmiSinkChecksBoundsChecksumsAndReservedFields() {
    var bad = hdmiEDID(legacyBlock)
    bad[254] ^= 1
    #expect(HDMISink.decode(bad) == nil)
    #expect(HDMISink.decode(hdmiEDID(legacyBlock).dropLast()) == nil)
    #expect(HDMISink.decode(hdmiEDID(legacyBlock + [0x6F, 0xD8])) == nil)
    #expect(HDMISink.decode(hdmiEDID(forumBlock + forumBlock)) == nil)
    let noFRL = HDMISink.decode(hdmiEDID([0xE7, 0x79, 0, 0, 1, 0, 0, 0]))
    #expect(noFRL?.maximumFRLGbps == 0 && noFRL?.supportsSCDC == false)
    #expect(noFRL?.maximumTMDSCharacterRateMHz == nil && noFRL?.supportsDSC == nil)
    let reserved = HDMISink.decode(hdmiEDID([0xE7, 0x79, 0, 0, 1, 120, 0x80, 0xF0]))
    #expect(reserved?.maximumFRLGbps == nil && reserved?.maximumTMDSCharacterRateMHz == 600)
}
