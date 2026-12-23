// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import IOKit
import Darwin

/// Bind every required symbol before opening a subscription. No private framework is linked at launch.
final class SiliconIOReportAPI {
    typealias CopyChannels = @convention(c) (UInt64, UInt64) -> Unmanaged<CFDictionary>?
    typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<CFTypeRef>?
    typealias Sample = @convention(c) (CFTypeRef, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    typealias Text = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    typealias Identifier = @convention(c) (CFDictionary) -> UInt64
    typealias Count = @convention(c) (CFDictionary) -> Int32
    typealias StateName = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    typealias Value = @convention(c) (CFDictionary, Int32) -> Int64

    let copyChannels: CopyChannels
    let subscribe: Subscribe
    let sample: Sample
    let group: Text
    let subgroup: Text
    let name: Text
    let unit: Text
    let driverID: Identifier
    let channelID: Identifier
    let stateCount: Count
    let stateName: StateName
    let residency: Value
    let integer: Value
    private let library: UnsafeMutableRawPointer

    init?() {
        guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW | RTLD_LOCAL) else { return nil }
        func bind<T>(_ symbol: String, _ type: T.Type) -> T? {
            dlsym(library, symbol).map { unsafeBitCast($0, to: T.self) }
        }
        guard let copyChannels = bind("IOReportCopyAllChannels", CopyChannels.self),
              let subscribe = bind("IOReportCreateSubscription", Subscribe.self),
              let sample = bind("IOReportCreateSamples", Sample.self),
              let group = bind("IOReportChannelGetGroup", Text.self),
              let subgroup = bind("IOReportChannelGetSubGroup", Text.self),
              let name = bind("IOReportChannelGetChannelName", Text.self),
              let unit = bind("IOReportChannelGetUnitLabel", Text.self),
              let driverID = bind("IOReportChannelGetDriverID", Identifier.self),
              let channelID = bind("IOReportChannelGetChannelID", Identifier.self),
              let stateCount = bind("IOReportStateGetCount", Count.self),
              let stateName = bind("IOReportStateGetNameForIndex", StateName.self),
              let residency = bind("IOReportStateGetResidency", Value.self),
              let integer = bind("IOReportSimpleGetIntegerValue", Value.self) else {
            dlclose(library)
            return nil
        }
        self.library = library
        self.copyChannels = copyChannels
        self.subscribe = subscribe
        self.sample = sample
        self.group = group
        self.subgroup = subgroup
        self.name = name
        self.unit = unit
        self.driverID = driverID
        self.channelID = channelID
        self.stateCount = stateCount
        self.stateName = stateName
        self.residency = residency
        self.integer = integer
    }

    deinit { dlclose(library) }
    func string(_ function: Text, _ channel: CFDictionary) -> String {
        (function(channel)?.takeUnretainedValue() as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func key(_ channel: CFDictionary) -> SiliconChannelKey {
        SiliconChannelKey(driver: driverID(channel), channel: channelID(channel))
    }
}

struct SiliconChannelKey: Hashable {
    let driver: UInt64
    let channel: UInt64
}

enum SiliconRegistry {
    static func services(_ className: String, _ read: (io_registry_entry_t) -> Void) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            read(entry)
            IOObjectRelease(entry)
        }
    }

    static func property(_ entry: io_registry_entry_t, _ name: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func brand() -> String {
        var length = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &length, nil, 0) == 0, length > 0, length < 256 else { return "" }
        var bytes = [UInt8](repeating: 0, count: length)
        guard sysctlbyname("machdep.cpu.brand_string", &bytes, &length, nil, 0) == 0 else { return "" }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// pmgr DVFS records contain little-endian (frequency, voltage) UInt32 pairs.
    static func table(_ data: Data?, scale: Double) -> [Double]? {
        guard let data, !data.isEmpty, data.count.isMultiple(of: 8) else { return nil }
        return stride(from: 0, to: data.count, by: 8).map { offset in
            let raw = (0..<4).reduce(UInt32(0)) { $0 | UInt32(data[offset + $1]) << (8 * $1) }
            return Double(raw) / scale
        }
    }

    static func frequencyTables(chip: String) -> [String: [Double]] {
        let hz = ["Apple M1", "Apple M2", "Apple M3", "Apple A1"].contains { chip.hasPrefix($0) }
        let khz = ["Apple M4", "Apple M5", "Apple M6"].contains { chip.hasPrefix($0) }
        var candidates: [String: [[Double]]] = [:]
        services("AppleARMIODevice") { entry in
            var bytes = [CChar](repeating: 0, count: 128)
            guard IORegistryEntryGetName(entry, &bytes) == KERN_SUCCESS else { return }
            let name = String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard name == "pmgr" || name == "pmgr-child" else { return }
            if let gpu = table(property(entry, "voltage-states9") as? Data, scale: 1e6) { candidates["gpu", default: []].append(gpu) }
            guard hz || khz else { return }
            let scale = hz ? 1e6 : 1e3
            // Generation-specific layouts are selected once; absent tables remain absent.
            var keys: [String: String] = [:]
            if chip.hasPrefix("Apple M5") || chip.hasPrefix("Apple M6") {
                if let data = property(entry, "acc-clusters") as? Data, data.count.isMultiple(of: 8) {
                    let records = stride(from: 0, to: data.count, by: 8).map { (index: data[$0], tier: data[$0 + 1]) }
                    let highest = records.map(\.tier).max()
                    for record in records {
                        let tier = record.tier == highest ? "p" : (record.tier == 0 ? "e" : "m")
                        if records.filter({ $0.tier == record.tier }).count == 1 { keys[tier] = "voltage-states\(record.index)-sram" }
                    }
                }
            } else {
                keys = ["e": "voltage-states1-sram", "p": "voltage-states5-sram"]
            }
            for (tier, key) in keys {
                if let values = table(property(entry, key) as? Data, scale: scale) { candidates[tier, default: []].append(values) }
            }
        }
        // Duplicate identical per-die tables are safe; disagreement is unavailable.
        return candidates.compactMapValues { values in
            guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
            return first
        }
    }
}

enum SiliconCLPC {
    /// macOS 27 AppleCLPC aggregate report identifiers, keyed by the actual driver bundle.
    /// Low words identify the firmware counters; upper words are report-table indices.
    /// No counter probing or source substitution occurs during monitoring.
    static func identifiers(bundle: String, major: Int) -> [String: UInt64] {
        guard major == 27 else { return [:] }
        let words: [UInt32]
        switch bundle {
        case "com.apple.driver.AppleT6000CLPCv3": words = [0x47479059, 0x4519bf1e, 0x9aaa17f8]
        case "com.apple.driver.AppleT6002CLPC": words = [0xb501816b, 0x9e2c3e8b, 0x14d5a574]
        case "com.apple.driver.AppleT6020CLPC": words = [0xe301cd75, 0x8f34cc7a, 0x7415fb0f]
        case "com.apple.driver.AppleT6022CLPC": words = [0x76f5fd21, 0x90624499, 0x3c097307]
        case "com.apple.driver.AppleT6030CLPC": words = [0xbe03a01a, 0x472d6c9c, 0xb8990c38]
        case "com.apple.driver.AppleT6031CLPC": words = [0xd81e0084, 0x1085f98b, 0x313a3be1]
        case "com.apple.driver.AppleT6032CLPC": words = [0xf4a21308, 0x85e80513, 0x63dc8e25]
        case "com.apple.driver.AppleT6041CLPC": words = [0x263cf1f0, 0x22e4cf59, 0x7849fb5c]
        case "com.apple.driver.AppleT6050CLPC": words = [0xd3ab60bb, 0x27cd4ce5, 0x8c0f1c59]
        case "com.apple.driver.AppleT6050dCLPC": words = [0x18b3010e, 0xedeca11a, 0x188bd883]
        case "com.apple.driver.AppleT8103CLPCv3": words = [0x2cdd31f2, 0x21becf42, 0x0667fb81]
        case "com.apple.driver.AppleT8112CLPC": words = [0xb5435137, 0x638d9d52, 0xea089c36]
        case "com.apple.driver.AppleT8122CLPC": words = [0x54b51c99, 0xce2dd9dc, 0x960afe2f]
        case "com.apple.driver.AppleT8132CLPC": words = [0x4a854d94, 0x3b3e3b79, 0x1ff4a9ec]
        case "com.apple.driver.AppleT8140CLPC": words = [0x9bf54436, 0xef70589c, 0x569d941b]
        case "com.apple.driver.AppleT8142CLPC": words = [0x43708744, 0x6a010933, 0xbc5efdf0]
        case "com.apple.driver.AppleT8152CLPC": words = [0x485d4bfc, 0x11784654, 0x9380c6bb]
        default: return [:]
        }
        return ["cpu": UInt64(16) << 32 | UInt64(words[0]), "gpu": UInt64(25) << 32 | UInt64(words[1]), "ane": UInt64(24) << 32 | UInt64(words[2])]
    }

    static func channels(major: Int) -> [NSDictionary] {
        var result: [NSDictionary] = []
        SiliconRegistry.services("AppleCLPC") { entry in
            var driver: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &driver) == KERN_SUCCESS,
                  let bundle = SiliconRegistry.property(entry, "CFBundleIdentifier") as? String else { return }
            for (component, id) in identifiers(bundle: bundle, major: major) {
                // IOReport scalar integer / power category / one element, energy in nJ.
                let format = UInt64(1) | UInt64(2) << 16 | UInt64(1) << 32
                let unit = UInt64(3) << 56 | UInt64(118) << 32
                result.append(NSMutableDictionary(dictionary: [
                    "DriverID": NSNumber(value: driver), "DriverName": "AppleCLPC",
                    "IOReportGroupName": "Calcifer CLPC", "IOReportSubGroupName": "Energy",
                    "IOReportChannelInfo": ["IOReportChannelUnit": NSNumber(value: unit)],
                    "LegendChannel": [NSNumber(value: id), NSNumber(value: format), component],
                ]))
            }
        }
        return result
    }
}
