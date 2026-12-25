// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Testing
@testable import Susuwatari

@Test func portAssociationRequiresExactKindAndNumber() {
    let usb: [String: Any] = ["ParentPortTypeDescription": "USB-C", "ParentBuiltInPortNumber": 1]
    let magsafe: [String: Any] = ["ParentPortTypeDescription": "MagSafe 3", "ParentBuiltInPortNumber": 1]
    let u = PortIdentity.parse(usb, parent: true), m = PortIdentity.parse(magsafe, parent: true)
    #expect(u != nil && m != nil && u != m)
    #expect(PortIdentity.parse(["ParentBuiltInPortNumber": 1], parent: true) == nil)
    #expect(PortIdentity.parse(["ParentPortTypeDescription": "USB-C", "ParentBuiltInPortType": 17, "ParentBuiltInPortNumber": 1], parent: true) == nil)
    if let u { #expect(PortCollector.unique([.init(identity: u, properties: usb), .init(identity: u, properties: usb)]).isEmpty) }
}

@Test func portMissingZeroMalformedAndUnits() {
    #expect(PortValue.uint(nil) == nil)
    #expect(PortValue.uint(0) == 0)
    #expect(PortValue.uint(true) == nil)
    #expect(PortValue.uint(-1) == nil)
    #expect(PortValue.uint(1.5) == nil)
    #expect(PortValue.rate("480 Mbps") == 0.48)
    #expect(PortValue.rate("5.4 Gbps (HBR2)") == 5.4)
    #expect(PortValue.rate("Unknown") == nil)
    #expect(PortValue.words([Data([1, 0, 0, 0]), Data([2])]) == nil)
}

@Test func cableDecodingDoesNotInventIdentityOrReservedCapabilities() throws {
    let header = UInt32(3 << 27) | 0x1234
    let cableVDO = UInt32((3 << 9) | (2 << 5) | (1 << 17) | 4)
    let m: [String: Any] = ["VDOs": [header, 12, UInt32(0x56780001), cableVDO]]
    let cable = try #require(PortCableDecoder.decode(metadata: m, revision: 3, serial: nil))
    #expect(cable.profileKey == nil)
    #expect(cable.maxCurrentAmps == 5 && cable.ratedPowerWatts == 240)
    #expect(cable.maxDataGbps == 80 && cable.maxVoltageVolts == 50)
    #expect(cable.supportsVideo == nil)
    let ambiguous: [String: Any] = ["VDOs": [header, 0, 0, UInt32((3 << 5) | 3)]]
    let reserved = try #require(PortCableDecoder.decode(metadata: ambiguous, revision: 3, serial: nil))
    #expect(reserved.maxCurrentAmps == nil && reserved.maxDataGbps == nil)
    #expect(PortCableDecoder.decode(metadata: ["VDOs": [UInt32(6 << 27), 0, 0, 1]], revision: 3, serial: nil) == nil)
}

@Test func cableAndConnectionIdentityStayLocal() throws {
    let secret = "TEST-CABLE-SERIAL-1234"
    let m: [String: Any] = ["VDOs": [UInt32(3 << 27) | 1, 2, UInt32(3 << 16), UInt32(1 << 5)]]
    let cable = try #require(PortCableDecoder.decode(metadata: m, revision: 3, serial: secret))
    #expect(cable.profileKey != nil)
    let session = try #require(PortCableDecoder.sessionKey("00000000-0000-0000-0000-000000000001"))
    let port = Susuwatari.Port(kind: .usbC, number: 1, connected: true, activeTransports: [], connectionCount: 0,
                    overcurrentCount: nil, cable: cable, sessionKey: session)
    let encoded = String(decoding: try JSONEncoder().encode(port), as: UTF8.self)
    #expect(!encoded.contains(secret) && !encoded.contains("profileKey") && !encoded.contains("sessionKey"))
    #expect(!encoded.contains(session) && !encoded.contains(cable.profileKey!))
    #expect(PortCableDecoder.sessionKey("00000000-0000-0000-0000-000000000000") == nil)
    #expect(PortCableDecoder.profileKey(serial: "0000", vendor: 1, product: 2) == nil)
}

@Test func thunderboltWidthsPreserveAsymmetricDirections() {
    #expect(PortCollector.thunderboltLanes(4, transmit: true) == 3)
    #expect(PortCollector.thunderboltLanes(4, transmit: false) == 1)
    #expect(PortCollector.thunderboltRate(code: 2, lanes: 3) == 120)
    #expect(PortCollector.thunderboltRate(code: 4, lanes: 2) == 40)
    #expect(PortCollector.thunderboltRate(code: 16, lanes: 2) == nil)
    #expect(PortCollector.thunderboltLanes(16, transmit: true) == nil)
    #expect(PortCollector.thunderboltRate(code: 0, lanes: 0) == 0)
}

@Test func stableRootFaultKeysDoNotDependOnEnumerationOrder() throws {
    let path = "IOService:/controller/Port-USB-C@2"
    let a = try #require(PortRootHealth.parse(node: "usb-drd1-port-ss", path: path,
        statistics: ["kPortStatEnumerationFailureCount": 0, "kPortStatAddressFailureCount": 3,
                     "kPortStatEOF2ViolationCount": 4, "kPortStatUSB3LinkFailureCount": 8,
                     "kPortStatUSB3LinkFailureCountForDevice": 2]))
    let b = try #require(PortRootHealth.parse(node: "usb-drd1-port-hs", path: path,
        statistics: ["kPortStatAddressFailureCount": 1]))
    #expect(a.faults["usb-drd1-port-ss/enumeration"] == 0)
    #expect(a.faults["usb-drd1-port-ss/training"] == 8)
    #expect(b.faults["usb-drd1-port-hs/enumeration"] == nil)
    #expect(Set(a.faults.keys).isDisjoint(with: b.faults.keys))
    #expect(a.connectionFindings.count == 1)
    #expect(PortRootHealth.parse(node: "AppleUSB30HubPort", path: path, statistics: [:]) == nil)
}

@Test func thunderboltReadsRegistersOnlyForPhysicalAdaptersWithARouter() throws {
    let root = PortThunderbolt.Router(rootID: 1, registryID: 1, route: 0, upstream: nil)
    var requested: [String] = []
    var walks = 0
    func read(_ properties: [String: Any], router: PortThunderbolt.Router?) -> PortThunderbolt.Adapter? {
        requested.removeAll()
        return PortThunderbolt.readAdapter(property: { key in
            requested.append(key)
            return properties[key]
        }, router: {
            walks += 1
            return router
        })
    }
    #expect(read(["Adapter Type": 2], router: root) == nil)
    #expect(requested == ["Adapter Type"])
    #expect(read(["Adapter Type": 1], router: root) == nil)
    #expect(requested == ["Adapter Type", "Port Number"])
    #expect(walks == 0)

    let lane: [String: Any] = ["Adapter Type": 1, "Port Number": 3, "Socket ID": "2",
                               "Dual-Link Port": 4, "Current Link Speed": 0, "Supported Link Width": 2]
    #expect(read(lane, router: nil) == nil)
    #expect(requested == ["Adapter Type", "Port Number"])
    let adapter = try #require(read(lane, router: root))
    #expect(walks == 2)
    #expect(adapter.number == 3 && adapter.socket == 2 && adapter.dual == 4)
    #expect(PortValue.int(adapter.properties["Current Link Speed"]) == 0)
    #expect(adapter.properties["Current Link Width"] == nil)
    #expect(PortValue.int(adapter.properties["Supported Link Width"]) == 2)
    #expect(Set(requested).count == requested.count)
}

@Test func thunderboltPairsAndDirectPartnerHaveExactRootIdentity() throws {
    let root = PortThunderbolt.Router(rootID: 10, registryID: 10, route: 0, upstream: 7)
    let peer = PortThunderbolt.Router(rootID: 10, registryID: 20, route: 1, upstream: 3)
    let unrelated = PortThunderbolt.Router(rootID: 99, registryID: 30, route: 1, upstream: 3)
    let state: [String: Any] = ["Current Link Width": 2, "Current Link Speed": 4, "Supported Link Width": 2, "Supported Link Speed": 14]
    let h1 = PortThunderbolt.Adapter(router: root, number: 1, dual: 2, socket: 2, properties: state)
    let h2 = PortThunderbolt.Adapter(router: root, number: 2, dual: 1, socket: 2, properties: state)
    let remoteState: [String: Any] = ["Supported Link Width": 2, "Supported Link Speed": 12]
    let p1 = PortThunderbolt.Adapter(router: peer, number: 3, dual: nil, socket: 1, properties: remoteState)
    let other = PortThunderbolt.Adapter(router: unrelated, number: 3, dual: nil, socket: 2, properties: remoteState)
    let pair = try #require(PortThunderbolt.associate([h2, other, p1, h1])[PortIdentity(kind: .usbC, number: 2)])
    #expect(pair.host.number == 1 && pair.partner?.router.registryID == 20)
    let link = PortThunderbolt.link(pair, cable: nil, connected: true, cioActive: nil)
    #expect(link.hostMaximumGbps == 80 && link.partnerMaximumGbps == 40)
    #expect(link.negotiatedGbps == 40 && link.receiveGbps == 40)
    let idle = PortThunderbolt.link(pair, cable: nil, connected: false, cioActive: false)
    #expect(idle.active == false && idle.negotiatedGbps == nil)
    #expect(idle.fields.count == 2)
    #expect(PortThunderbolt.associate([h1, h1]).isEmpty)
}

@Test func linkDiagnosisSeparatesDeclarationsFromObservedFailure() {
    var link = PortLink(protocolName: "Test", active: true, negotiatedGbps: 20, hostMaximumGbps: 80,
                        cableMaximumGbps: 40, partnerMaximumGbps: 40, lanes: 2, restricted: nil, details: [])
    PortLinkDiagnosis.assess(&link)
    #expect(link.diagnosis == "Negotiated below the common declared limit")
    var unknown = PortLink(protocolName: "Test", active: false, negotiatedGbps: nil, hostMaximumGbps: 80,
                           cableMaximumGbps: nil, partnerMaximumGbps: nil, lanes: nil, restricted: nil, details: [])
    PortLinkDiagnosis.assess(&unknown)
    #expect(unknown.diagnosis == nil)
    var blocked = PortLink(protocolName: "Test", active: false, negotiatedGbps: nil, hostMaximumGbps: nil,
                           cableMaximumGbps: nil, partnerMaximumGbps: nil, lanes: nil, restricted: true, details: [])
    PortLinkDiagnosis.assess(&blocked)
    #expect(blocked.diagnosis == "Data transport blocked")
}
