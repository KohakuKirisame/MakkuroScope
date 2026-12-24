// SPDX-License-Identifier: AGPL-3.0-only
import Darwin
import Foundation
import Testing
@testable import Susuwatari

private let builtInEthernet = EthernetCollector.Adapter(name: "en0", builtIn: true, bus: .pci, entryID: 718232)
private let usbEthernet = EthernetCollector.Adapter(name: "en42", builtIn: false, bus: .usb(deviceID: 2938475), entryID: 634875)

@Test func ethernetTenGigabitSeparatesHostLinkAndCable() throws {
    let media = EthernetMedia(current: IFM_ETHER | IFM_AUTO, active: IFM_ETHER | IFM_2500_T | IFM_FDX,
        status: IFM_AVALID | IFM_ACTIVE,
        supported: [IFM_ETHER | IFM_AUTO, IFM_ETHER | IFM_10G_T, IFM_ETHER | IFM_1000_T,
                    IFM_ETHER | IFM_2500_T, IFM_ETHER | IFM_1000_T | IFM_FDX, IFM_ETHER | IFM_5000_T])
    let port = try #require(EthernetCollector.port(builtInEthernet, media: media, mtuBytes: 9000))
    let info = try #require(port.ethernet)
    #expect(port.kind == .ethernet && port.number == 1 && port.connected == true)
    #expect(info.builtIn == true && info.mtuBytes == 9000)
    #expect(info.supportedMedia == ["1000BASE-T", "2.5GBASE-T", "5GBASE-T", "10GBASE-T"])
    #expect(info.configuredMedia == "Autoselect" && info.activeMedia == "2.5GBASE-T")
    #expect(info.duplex == .full && info.cableMedium == .twistedPair)
    let link = try #require(port.links.first)
    #expect(link.hostMaximumGbps == 10 && link.negotiatedGbps == 2.5)
    #expect(link.cableMaximumGbps == nil && link.partnerMaximumGbps == nil)
    #expect(port.diagnostics.isEmpty && port.cable == nil)
    #expect(info.cableSections.map(\.title) == ["Ethernet link", "Ethernet cable"])
    #expect(info.cableSections.flatMap(\.rows).contains(HardwareField("Negotiated link speed", "2.5 Gb/s")))
}

@Test func ethernetInactiveAndInvalidStatusSuppressStaleMedia() throws {
    for (status, expected) in [(IFM_AVALID, false as Bool?), (IFM_ACTIVE, nil), (0, nil)] {
        let media = EthernetMedia(current: IFM_ETHER | IFM_10G_T, active: IFM_ETHER | IFM_10G_T | IFM_FDX,
                                  status: status, supported: [IFM_ETHER | IFM_10G_T])
        let port = try #require(EthernetCollector.port(builtInEthernet, media: media, mtuBytes: 0))
        let info = try #require(port.ethernet)
        #expect(port.connected == expected && info.mtuBytes == 0)
        #expect(port.activeTransports == expected.map { _ in [] })
        #expect(info.hostMaximumGbps == 10 && info.configuredMedia == "10GBASE-T")
        #expect(info.activeMedia == nil && info.duplex == nil && info.negotiatedGbps == nil)
        #expect(info.cableMedium == nil && port.links.first?.negotiatedGbps == nil)
    }
    let unavailable = try #require(EthernetCollector.port(builtInEthernet, media: nil, mtuBytes: nil))
    #expect(unavailable.connected == nil && unavailable.ethernet?.hostMaximumGbps == nil)
    #expect(unavailable.ethernet?.mtuBytes == nil)
}

@Test func ethernetExtendedMediaAndIncompleteDriverLists() throws {
    let optical = EthernetMedia(current: IFM_ETHER, active: IFM_ETHER | IFM_10G_SR | IFM_FDX,
                                status: IFM_AVALID | IFM_ACTIVE, supported: nil)
    #expect(optical.liveMode?.gbps == 10 && optical.liveMode?.medium == .optical)
    #expect(optical.advertised.maximum == nil)
    let extended25G: Int32 = IFM_ETHER | 1 | (2 << 16) // IFM_X(65), 25GBASE-T
    let extended = EthernetMedia(current: extended25G, active: extended25G | IFM_HDX | IFM_FDX,
                                 status: IFM_AVALID | IFM_ACTIVE, supported: [extended25G])
    #expect(extended.liveMode?.gbps == 25 && extended.duplex == nil)
    #expect(extended.configuredMedia == "25GBASE-T" && extended.advertised.maximum == 25)
    let partial = EthernetMedia(current: IFM_ETHER, active: IFM_ETHER | IFM_100_TX | IFM_HDX,
        status: IFM_AVALID | IFM_ACTIVE, supported: [IFM_ETHER | IFM_100_TX, IFM_ETHER | IFM_OTHER])
    #expect(partial.liveMode?.gbps == 0.1 && partial.duplex == .half)
    #expect(partial.advertised.maximum == nil)
    let loop = EthernetMedia(current: IFM_ETHER, active: IFM_ETHER | IFM_1000_T | IFM_LOOP,
                              status: IFM_AVALID | IFM_ACTIVE, supported: [IFM_ETHER | IFM_1000_T | IFM_LOOP])
    #expect(loop.liveMode == nil && loop.linkActive == nil && loop.advertised.maximum == nil)
}

@Test func ethernetRejectsPseudoInterfacesAndInternalLinks() {
    for name in ["AppleThunderboltIPPort", "AppleUSBDeviceNCM11Data", "IOUSBDeviceInterface",
                 "AppleUSBEthernetHost", "IO80211Controller", "IOUserNetworkWLAN", "AppleVirtIOEthernet"] {
        #expect(EthernetCollector.excludedProvider(name))
    }
    for name in ["bridge0", "awdl0", "en", "en-2", "en00", "en09", "en4294967296", "en1\0"] {
        let adapter = EthernetCollector.Adapter(name: name, builtIn: nil, bus: .pci, entryID: nil)
        #expect(EthernetCollector.port(adapter, media: nil, mtuBytes: nil) == nil)
    }
    let generic = EthernetMedia(current: IFM_ETHER, active: IFM_ETHER | IFM_FDX,
                                status: IFM_AVALID | IFM_ACTIVE, supported: [IFM_ETHER | IFM_AUTO])
    #expect(EthernetCollector.port(usbEthernet, media: generic, mtuBytes: 1500) == nil)
}

@Test func ethernetUSBJoinsAndLocalIdentityStayOutOfJSON() throws {
    let media = EthernetMedia(current: IFM_ETHER, active: IFM_ETHER | IFM_10G_T | IFM_FDX,
                              status: IFM_AVALID | IFM_ACTIVE, supported: [IFM_ETHER | IFM_10G_T])
    let port = try #require(EthernetCollector.port(usbEthernet, media: media, mtuBytes: 1500))
    let info = try #require(port.ethernet)
    #expect(port.number == 43 && info.builtIn == false && info.attachment == "USB")
    #expect(info.usbDeviceEntryID == 2938475 && info.interfaceName == "en42")
    #expect(port.sessionKey != nil && info.negotiatedGbps == 10)
    let json = String(decoding: try JSONEncoder().encode(port), as: UTF8.self)
    #expect(json.contains("10GBASE-T") && json.contains("negotiatedGbps"))
    for token in ["interfaceName", "en42", "2938475", "634875", "usbDeviceEntryID", "sessionKey"] {
        #expect(!json.contains(token))
    }
}
