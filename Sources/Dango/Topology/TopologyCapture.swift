// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Susuwatari
import IOKit

extension USBTopology {
    public static func capture() -> USBTopology? {
        var failed = false
        var drivers: [UInt64: String] = [:]
        var devices: [UInt64: String] = [:]
        guard let roots = RegistryEntry.collect("AppleUSBHostController", { entry -> USBTopologyNode? in
            var buffer = [CChar](repeating: 0, count: 512)
            let location: UInt32? = entry.integer("locationID")
            let className = topologyClass(entry.handle)
            IORegistryEntryGetLocationInPlane(entry.handle, kIOServicePlane, &buffer)
            let address = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let identity = location.map { "locationID-" + String($0, radix: 16) }
                ?? (!address.isEmpty ? "service-address-" + address : topologyEntryIdentity(entry.handle))
            let route = className + "/" + identity
            let children = topologyChildren(entry.handle, route: route, inheritedPort: nil, depth: 0, failed: &failed,
                                            drivers: &drivers, devices: &devices)
            return USBTopologyNode(id: route, name: className, kind: .controller, registryClass: className, children: children)
        }), !failed else { return nil }
        // Group the two companion bus paths of each physical connector ahead of internal buses.
        let sorted = roots.sorted {
            let a = $0.children.compactMap(\.physicalPort).min() ?? Int.max
            let b = $1.children.compactMap(\.physicalPort).min() ?? Int.max
            return a == b ? $0.id < $1.id : a < b
        }
        var topology = USBTopology(nodes: sorted)
        topology.driverRoutes = drivers
        topology.deviceRoutes = devices
        let ids = topology.flattenedNodes.map(\.id)
        guard Set(ids).count == ids.count else { return nil }
        return topology.samplingTraffic()
    }
}

private func topologyProperty(_ entry: io_registry_entry_t, _ name: String) -> AnyObject? {
    IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}
private func topologyInteger(_ entry: io_registry_entry_t, _ name: String) -> Int? {
    guard let value = topologyProperty(entry, name), CFGetTypeID(value) == CFNumberGetTypeID(),
          let number = value as? NSNumber else { return nil }
    return Int(exactly: number)
}
private func topologyString(_ entry: io_registry_entry_t, _ name: String) -> String? {
    guard let value = topologyProperty(entry, name) as? String, !value.isEmpty else { return nil }
    return String(value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(String.init).joined().prefix(160))
}
private func topologyClass(_ entry: io_registry_entry_t) -> String {
    var bytes = [CChar](repeating: 0, count: 128)
    guard IOObjectGetClass(entry, &bytes) == KERN_SUCCESS else { return "Unknown USB class" }
    return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
}
private func topologyPhysicalPort(_ entry: io_registry_entry_t) -> Int? {
    guard let path = topologyProperty(entry, "UsbIOPort") as? String,
          let leaf = path.split(separator: "/").last else { return nil }
    let pair = leaf.split(separator: "@")
    guard pair.count == 2, pair[0] == "Port-USB-C", let port = Int(pair[1], radix: 16), port > 0 else { return nil }
    return port
}
private func topologyChildren(_ entry: io_registry_entry_t, route: String, inheritedPort: Int?, depth: Int,
                              failed: inout Bool, drivers: inout [UInt64: String], devices: inout [UInt64: String]) -> [USBTopologyNode] {
    guard depth < 64 else { failed = true; return [] }
    var iterator: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { failed = true; return [] }
    defer { IOObjectRelease(iterator) }
    var results: [USBTopologyNode] = []
    while case let child = IOIteratorNext(iterator), child != 0 {
        defer { IOObjectRelease(child) }
        let registryClass = topologyClass(child)
        if registryClass.hasSuffix("UserClient") { continue }
        if IOObjectConformsTo(child, "IOBlockStorageDriver") != 0 {
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(child, &id) == KERN_SUCCESS { drivers[id] = route }
            continue
        }
        let isDevice = IOObjectConformsTo(child, "IOUSBHostDevice") != 0 || IOObjectConformsTo(child, "IOUSBDevice") != 0
        let isPort = IOObjectConformsTo(child, "AppleUSBHostPort") != 0
        let physicalPort = topologyPhysicalPort(child) ?? inheritedPort
        let portNumber = USBTopology.busIndex(topologyProperty(child, "port"))
        let location = topologyInteger(child, "locationID")
        let portIdentity = portNumber.map { "port-index-\($0)" } ?? topologyEntryIdentity(child)
        let deviceIdentity = location.map { "locationID-" + String(UInt32(truncatingIfNeeded: $0), radix: 16) } ?? topologyEntryIdentity(child)
        let component = registryClass + "-" + (isPort ? portIdentity : deviceIdentity)
        let childRoute = (isDevice || isPort) ? route + "/" + component : route
        if isDevice {
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(child, &id) == KERN_SUCCESS { devices[id] = childRoute }
        }
        let descendants = topologyChildren(child, route: childRoute, inheritedPort: physicalPort, depth: depth + 1,
                                           failed: &failed, drivers: &drivers, devices: &devices)
        guard isDevice || isPort else { results += descendants; continue }
        let device = isDevice ? USBDevice(vendorID: topologyInteger(child, "idVendor").flatMap(UInt16.init(exactly:)), productID: topologyInteger(child, "idProduct").flatMap(UInt16.init(exactly:)), deviceClass: topologyInteger(child, "bDeviceClass").flatMap(UInt8.init(exactly:))) : nil
        let product = topologyString(child, "USB Product Name")
        let lowerName = product?.lowercased() ?? ""
        let kind: USBTopologyNode.Kind = isPort ? .port : lowerName.contains("dock") ? .dock : lowerName.contains("adapter") || lowerName.contains("adaptor") ? .adapter : device?.deviceClass == 9 ? .hub : .device
        let name: String
        if isPort {
            let path = registryClass.hasPrefix("AppleUSB20") ? "USB 2" :
                registryClass.hasPrefix("AppleUSB30") ? "USB 3" : "USB"
            let location = physicalPort.map { "USB-C \($0) · " } ?? ""
            name = location + path + " bus port " + (portNumber.map(String.init) ?? "—")
        } else {
            name = product ?? "USB \(device?.vendorHex ?? "????"):\(device?.productHex ?? "????")"
        }
        let speed = topologyInteger(child, "Device Speed").flatMap { USBTopology.speedMbps(code: $0) }
        var descriptors: [String: String] = [:]
        for key in ["idVendor", "idProduct", "bDeviceClass", "bDeviceSubClass", "bDeviceProtocol", "bcdUSB", "bcdDevice", "bMaxPacketSize0", "bNumConfigurations", "bConfigurationValue", "bNumPorts"] {
            if let value = topologyInteger(child, key) { descriptors[key] = "\(value) (0x\(String(value, radix: 16).uppercased()))" }
        }
        if let vendor = topologyString(child, "USB Vendor Name") { descriptors["USB Vendor Name"] = vendor }
        if isDevice { descriptors.merge(topologyDescriptors(child, speedMbps: speed)) { _, current in current } }
        results.append(USBTopologyNode(id: childRoute, name: name, kind: kind, registryClass: registryClass,
            physicalPort: physicalPort, portNumber: isPort ? portNumber : nil, device: device, speedMbps: speed,
            allocatedMilliamps: topologyInteger(child, "UsbPowerSinkAllocation"), budgetMilliamps: topologyInteger(child, "kUSBWakePortCurrentLimit"),
            descriptors: descriptors, classificationEvidence: kind == .dock || kind == .adapter ? "Estimated from reported product name" : "Reported USB class", children: descendants))
    }
    if IOIteratorIsValid(iterator) == 0 { failed = true }
    return results.sorted { $0.id < $1.id }
}

extension USBTopology {
    // The port property is a little-endian device-tree integer on Apple Silicon.
    // PortNumber identifies the connector and must never be used as the bus index.
    static func busIndex(_ raw: Any?) -> Int? {
        if let data = raw as? Data, data.count == 4 {
            return data.reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        guard let n = raw as? NSNumber, CFGetTypeID(n) == CFNumberGetTypeID() else { return nil }
        return Int(exactly: n)
    }

    static func speedMbps(code: Int) -> Double? {
        switch code { case 0: 1.5; case 1: 12; case 2: 480; case 3: 5_000; case 4: 10_000; case 5: 20_000; default: nil }
    }
}

private func topologyEntryIdentity(_ entry: io_registry_entry_t) -> String {
    var identifier: UInt64 = 0
    IORegistryEntryGetRegistryEntryID(entry, &identifier)
    return "registry-session-\(identifier)"
}
