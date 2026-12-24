// SPDX-License-Identifier: AGPL-3.0-only
import Darwin
import Foundation
import IOKit
import SystemConfiguration

enum EthernetCollector {
    struct Adapter {
        let name: String
        let builtIn: Bool?
        let bus: Bus
        let entryID: UInt64?

        enum Bus {
            case usb(deviceID: UInt64?)
            case pci
        }

        var number: Int? {
            guard let unit = UInt32(name.dropFirst(2)), name == "en\(unit)",
                  name.utf8.count < IFNAMSIZ else { return nil }
            return Int(unit) + 1
        }
    }

    static func capture() -> [Port]? {
        guard let candidates: [Adapter] = RegistryEntry.collect("IOEthernetInterface", { entry in
            guard let name = entry.property("BSD Name") as? String, name.hasPrefix("en"),
                  entry.integer("IOInterfaceType") == IFT_ETHER, let bus = hostBus(entry) else { return nil }
            return Adapter(name: name, builtIn: PortValue.bool(entry.property("IOBuiltin")),
                           bus: bus, entryID: registryID(entry.handle))
        }) else { return nil }
        guard !candidates.isEmpty else { return [] }
        // SystemConfiguration alone also includes Thunderbolt IP and USB device-mode links.
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        let wired = interfaces.filter { SCNetworkInterfaceGetInterfaceType($0) == kSCNetworkInterfaceTypeEthernet }
        let byName = Dictionary(grouping: wired) { SCNetworkInterfaceGetBSDName($0) as String? }
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        defer { if fd >= 0 { close(fd) } }
        return Dictionary(grouping: candidates, by: \.name).values.compactMap { rows -> Port? in
            guard rows.count == 1, let adapter = rows.first, adapter.number != nil,
                  let matches = byName[adapter.name], matches.count == 1, let interface = matches.first else { return nil }
            var mtu: Int32 = -1
            let hasMTU = SCNetworkInterfaceCopyMTU(interface, &mtu, nil, nil)
            let media = fd >= 0 ? mediaOptions(fd, name: adapter.name) : nil
            return port(adapter, media: media, mtuBytes: hasMTU && mtu >= 0 ? Int(mtu) : nil)
        }.sorted { $0.number < $1.number }
    }

    private static func registryID(_ entry: io_registry_entry_t) -> UInt64? {
        var value: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(entry, &value) == KERN_SUCCESS ? value : nil
    }

    // A real Thunderbolt Ethernet adapter has a PCI or USB endpoint. A Thunderbolt
    // networking port, a Wi-Fi controller and a USB gadget can all have BSD enN names.
    static func excludedProvider(_ name: String) -> Bool {
        let value = name.lowercased()
        return ["80211", "wlan", "wifi", "airport", "thunderboltip", "appleusbdevice",
                "iousbdeviceinterface", "usbethernethost", "iphone", "tether", "rndis",
                "virtio", "virtual", "vmware", "parallels"].contains { value.contains($0) }
    }

    private static func hostBus(_ entry: RegistryEntry) -> Adapter.Bus? {
        var cursor = entry.handle
        defer { if cursor != entry.handle { IOObjectRelease(cursor) } }
        while true {
            var parent: io_registry_entry_t = IO_OBJECT_NULL
            guard IORegistryEntryGetParentEntry(cursor, kIOServicePlane, &parent) == KERN_SUCCESS,
                  parent != IO_OBJECT_NULL else { return nil }
            if cursor != entry.handle { IOObjectRelease(cursor) }
            cursor = parent
            guard let name = IOObjectCopyClass(cursor)?.takeRetainedValue() as String?,
                  !excludedProvider(name) else { return nil }
            let node = RegistryEntry(handle: cursor)
            if IOObjectConformsTo(cursor, "IOUSBHostDevice") != 0 {
                // iOS devices can also publish a CDC network function over the USB host bus.
                if node.integer("idVendor") == 0x05ac, let product: UInt16 = node.integer("idProduct"),
                   (0x1200...0x12ff).contains(product) { return nil }
                return .usb(deviceID: registryID(cursor))
            }
            if IOObjectConformsTo(cursor, "IOPCIDevice") != 0 {
                // PCI class/subclass 02/00, stored little-endian in the device tree.
                guard let code = node.property("class-code") as? Data,
                      code.count >= 3, code[1] == 0, code[2] == 2 else { return nil }
                return .pci
            }
        }
    }

    private static func mediaOptions(_ fd: Int32, name: String) -> EthernetMedia? {
        // SIOCGIFXMEDIA = _IOWR('i', 72, struct ifmediareq) in sys/sockio.h.
        // Swift cannot import the function-like ioctl macro. Query only, never set media.
        let command = UInt(IOC_INOUT) | (UInt(MemoryLayout<ifmediareq>.size) << 16)
            | (UInt(UInt8(ascii: "i")) << 8) | 72
        var request = ifmediareq()
        guard name.utf8.count < IFNAMSIZ else { return nil }
        withUnsafeMutableBytes(of: &request.ifm_name) { $0.copyBytes(from: name.utf8) }
        guard ioctl(fd, command, &request) == 0 else { return nil }
        var supported: [Int32]?
        // Preserve the first query's status if the advertised list changes or disappears.
        if (1...4096).contains(request.ifm_count) {
            var list = request
            var words = [Int32](repeating: 0, count: Int(list.ifm_count))
            let result = words.withUnsafeMutableBufferPointer { buffer in
                list.ifm_ulist = buffer.baseAddress
                defer { list.ifm_ulist = nil }
                return ioctl(fd, command, &list)
            }
            if result == 0, list.ifm_count > 0, list.ifm_count <= words.count {
                supported = Array(words.prefix(Int(list.ifm_count)))
                request = list
            }
        }
        return EthernetMedia(current: request.ifm_current, active: request.ifm_active,
                             status: request.ifm_status, supported: supported)
    }

    static func port(_ adapter: Adapter, media: EthernetMedia?, mtuBytes: Int?) -> Port? {
        guard let number = adapter.number else { return nil }
        let advertised = media?.advertised
        let live = media?.liveMode
        let bus: String
        var usbID: UInt64?
        switch adapter.bus {
        case .usb(let id):
            // Generic USB NCM interfaces also represent phones and peer links.
            guard advertised?.modes != nil || live != nil else { return nil }
            usbID = id
            bus = "USB"
        case .pci:
            bus = "PCI / PCIe"
        }
        let info = EthernetInspection(interfaceName: adapter.name, usbDeviceEntryID: usbID,
            builtIn: adapter.builtIn, attachment: bus, mtuBytes: mtuBytes,
            supportedMedia: advertised?.modes, hostMaximumGbps: advertised?.maximum,
            configuredMedia: media?.configuredMedia, linkActive: media?.linkActive,
            activeMedia: live?.name, negotiatedGbps: live?.gbps, duplex: media?.duplex,
            cableMedium: live?.medium)
        let link = PortLink(protocolName: "Ethernet", active: info.linkActive,
            negotiatedGbps: info.negotiatedGbps, hostMaximumGbps: info.hostMaximumGbps,
            cableMaximumGbps: nil, partnerMaximumGbps: nil, lanes: nil, restricted: nil, details: [])
        return Port(kind: .ethernet, number: number, connected: info.linkActive,
            activeTransports: info.linkActive.map { $0 ? ["Ethernet"] : [] },
            connectionCount: nil, overcurrentCount: nil, links: [link],
            sessionKey: adapter.entryID.map { "ethernet-\($0)" }, ethernet: info)
    }
}
