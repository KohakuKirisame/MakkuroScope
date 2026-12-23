// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Susuwatari
import IOKit

struct EnergyCapture {
    var charger: ChargerIdentity?
    var battery: BatteryStatus?
    var channels: [PowerChannel] = []
    var ports: [PortPower] = []
    var soleInputPortID: String?
}

private struct EnergyPort {
    let id: String
    let identity: String?
    let connected: Bool?
}
private struct EnergySource {
    let identity: String?
    let options: [PowerContract]?
    let selected: PowerContract?
}

enum EnergyReader {
    static func capture(onAC: Bool, condition: String?) -> EnergyCapture {
        var result = EnergyCapture()
        let smc = EnergySMC()
        let batteries: [[String: Any]] = RegistryEntry.collect("AppleSmartBattery") { entry in
            var fields: [String: Any] = [:]
            for key in ["BatteryInstalled", "BatteryData", "CycleCount", "FullyCharged", "ExternalConnected", "ExternalChargeCapable", "Voltage", "InstantAmperage", "ChargerData", "AdapterDetails"] {
                fields[key] = entry.property(key)
            }
            return fields
        } ?? []
        if batteries.count == 1, let fields = batteries.first {
            result.battery = battery(fields, condition: condition, temperatureCelsius: smc?.read("TB0T")?.float)
            if fields["ExternalConnected"] as? Bool == true {
                result.charger = charger(fields["AdapterDetails"] as? [String: Any])
            }
            if fields["BatteryInstalled"] as? Bool == true {
                let volts = number(fields["Voltage"]).map { $0 / 1000 }
                let amps = signedCurrent(fields["InstantAmperage"]).map { $0 / 1000 }
                result.channels.append(PowerChannel(id: "battery-net", title: "Battery net power", direction: "Positive when charging, negative when discharging", source: "AppleSmartBattery Voltage × InstantAmperage (fuel-gauge sampling cadence)", volts: volts, amps: amps, watts: product(volts, amps)))
            }
        }
        let ports: [EnergyPort] = RegistryEntry.collect("IOAccessoryManager") { entry in
            guard entry.property("BuiltIn") as? Bool == true,
                  let type = entry.property("PortTypeDescription") as? String,
                  type == "USB-C" || type.hasPrefix("MagSafe"),
                  let number: Int = entry.integer("PortNumber"), number > 0 else { return nil }
            return EnergyPort(id: "\(type == "USB-C" ? "USB-C" : "MagSafe") \(number)", identity: controllerIdentity(entry.handle), connected: entry.property("ConnectionActive") as? Bool)
        } ?? []
        let sources: [EnergySource] = RegistryEntry.collect("IOPortFeaturePowerSource") { entry in
            guard entry.property("PowerSourceName") as? String == "USB-PD" else { return nil }
            return EnergySource(identity: controllerIdentity(entry.handle), options: options(entry.property("PowerSourceOptions")), selected: option(entry.property("WinningPowerSourceOption")))
        } ?? []
        if let smc {
            result.channels.append(PowerChannel(id: "system-input", title: "System DC input", direction: "Into Mac", source: "AppleSMC PDTR / VD0R / ID0R", volts: smc.read("VD0R")?.float, amps: smc.read("ID0R")?.float, watts: smc.read("PDTR")?.float))
            if !onAC, result.battery?.installed == true {
                result.channels.append(PowerChannel(id: "battery-discharge", title: "Battery discharge rail", direction: "Battery to Mac", source: "AppleSMC PPBR", volts: nil, amps: nil, watts: smc.read("PPBR")?.float.flatMap { $0 >= 0 ? $0 : nil }))
            }
        }
        var smcChannels: [EnergySMCChannel] = []
        for index in 1...8 {
            guard let smc, let identity = smc.read("D\(index)UI")?.identity else { continue }
            let voltage = smc.read("D\(index)JV")?.float
            let current = smc.read("D\(index)JI")?.float
            let power = smc.read("D\(index)MP")?.unsigned.map { Double($0) / 1000 }
            let contract = power.map { PowerContract(volts: smc.read("D\(index)MV")?.unsigned.map { Double($0) / 1000 }, amps: smc.read("D\(index)MI")?.unsigned.map { Double($0) / 1000 }, watts: $0, source: "AppleSMC negotiated limit", fixedVoltage: nil) }
            smcChannels.append(EnergySMCChannel(identity: identity, voltage: voltage, current: current, present: smc.read("D\(index)PR")?.unsigned.map { $0 != 0 }, contract: contract))
        }
        let portIDs = Dictionary(grouping: ports, by: \.id)
        for port in ports.sorted(by: { $0.id < $1.id }) where portIDs[port.id]?.count == 1 {
            let identityUnique = port.identity.map { identity in ports.filter { $0.identity == identity }.count == 1 } ?? false
            let matchedSources = sources.filter { identityUnique && $0.identity == port.identity }
            let meter = uniqueMeter(identity: port.identity, portIdentities: ports.map(\.identity), meters: smcChannels)
            let supply = matchedSources.count == 1 ? matchedSources.first : nil
            let output: PowerChannel? = meter.map {
                PowerChannel(id: "port-\(port.id)-output", title: "\(port.id) measured output", direction: "Mac to peripheral", source: "AppleSMC DxJV × DxJI; unique controller identity", volts: $0.voltage, amps: $0.current, watts: product($0.voltage, $0.current))
            }
            if let output { result.channels.append(output) }
            let role: String?
            if port.connected == false { role = "Disconnected" }
            else if supply?.selected?.watts.map({ $0 > 0 }) == true { role = "Sink (selected PD option)" }
            else if let output, let watts = output.watts, watts > 0, meter?.present == true { role = "Source (measured output)" }
            else { role = nil }
            result.ports.append(PortPower(portID: port.id, role: role, connected: port.connected, advertisedOptions: supply?.options, selectedContract: supply?.selected, controllerContract: meter?.contract, output: output))
        }
        // Include all observed source nodes in the ambiguity check, even those without a resolved identity.
        let selected = sources.filter { ($0.selected?.watts ?? 0) > 0 }
        if onAC, selected.count == 1, let identity = selected.first?.identity,
           sources.allSatisfy({ $0.identity != nil }),
           let candidate = ports.first(where: { $0.identity == identity }),
           ports.filter({ $0.identity == identity }).count == 1,
           candidate.connected == true,
           result.ports.count == ports.count,
           result.ports.allSatisfy({ $0.portID == candidate.id || $0.connected == false || $0.role == "Source (measured output)" }),
           sources.allSatisfy({ $0.identity == identity || $0.options?.isEmpty == true }) {
            result.soleInputPortID = candidate.id
            if let input = result.channels.first(where: { $0.id == "system-input" }) {
                result.channels.append(PowerChannel(
                    id: "port-\(candidate.id)-input", title: "\(candidate.id) attributed input",
                    direction: "Into Mac", source: "System DC input attributed to the sole selected PD source",
                    volts: input.volts, amps: input.amps, watts: input.watts
                ))
            }
        }
        return result
    }

    static func uniqueMeter(identity: String?, portIdentities: [String?], meters: [EnergySMCChannel]) -> EnergySMCChannel? {
        guard let identity, portIdentities.filter({ $0 == identity }).count == 1 else { return nil }
        let matches = meters.filter { $0.identity == identity }
        return matches.count == 1 ? matches.first : nil
    }

    static func option(_ raw: Any?) -> PowerContract? {
        guard let fields = raw as? [String: Any] else { return nil }
        let volts = number(fields["Voltage (mV)"]).map { $0 / 1000 }
        let amps = number(fields["Max Current (mA)"]).map { $0 / 1000 }
        let watts = number(fields["Max Power (mW)"]).map { $0 / 1000 }
        guard volts != nil || amps != nil || watts != nil else { return nil }
        let fixed: Bool? = fields["Class"] == nil ? nil : (fields["Class"] as? String == "IOPortFeaturePowerSourceOptionFixed")
        return PowerContract(volts: volts, amps: amps, watts: watts, source: "IOPortFeaturePowerSource", fixedVoltage: fixed)
    }
    private static func options(_ raw: Any?) -> [PowerContract]? {
        let list: [Any]
        if let set = raw as? NSSet { list = set.allObjects }
        else if let array = raw as? [Any] { list = array }
        else { return nil }
        return list.compactMap(option).sorted { ($0.volts ?? -1, $0.amps ?? -1) < ($1.volts ?? -1, $1.amps ?? -1) }
    }
    static func battery(_ fields: [String: Any], condition: String? = nil, temperatureCelsius: Double? = nil) -> BatteryStatus {
        let data = fields["BatteryData"] as? [String: Any] ?? [:]
        let charge = fields["ChargerData"] as? [String: Any] ?? [:]
        let design = integer(data["DesignCapacity"])
        let full = integer(data["FullChargeCapacity"])
        return BatteryStatus(installed: fields["BatteryInstalled"] as? Bool, health: condition,
            healthPercent: design.flatMap { d in d > 0 ? full.map { 100 * Double($0) / Double(d) } : nil },
            cycleCount: integer(fields["CycleCount"]), designCapacityMAh: design, fullChargeCapacityMAh: full,
            remainingCapacityMAh: integer(data["AppleRawCurrentCapacity"]),
            temperatureCelsius: temperatureCelsius,
            fullyCharged: fields["FullyCharged"] as? Bool, externalConnected: fields["ExternalConnected"] as? Bool,
            externalChargeCapable: fields["ExternalChargeCapable"] as? Bool,
            chargeCurrentLimitAmps: number(charge["ChargingCurrent"]).map { $0 / 1000 },
            chargeVoltageLimitVolts: number(charge["ChargingVoltage"]).map { $0 / 1000 },
            notChargingReason: unsigned(charge["NotChargingReason"]), slowChargingReason: unsigned(charge["SlowChargingReason"]),
            inhibitReason: unsigned(charge["ChargerInhibitReason"]), thermallyLimitedSeconds: integer(charge["TimeChargingThermallyLimited"]))
    }
    private static func charger(_ fields: [String: Any]?) -> ChargerIdentity? {
        guard let fields else { return nil }
        let menu = (fields["UsbHvcMenu"] as? [[String: Any]])?.map { item in
            let volts = number(item["MaxVoltage"]).map { $0 / 1000 }
            let amps = number(item["MaxCurrent"]).map { $0 / 1000 }
            return PowerContract(volts: volts, amps: amps, watts: product(volts, amps), source: "AdapterDetails UsbHvcMenu (advertised)", fixedVoltage: nil)
        }
        return ChargerIdentity(name: fields["Name"] as? String, manufacturer: fields["Manufacturer"] as? String, description: fields["Description"] as? String, model: fields["Model"] as? String, reportedWatts: number(fields["Watts"]), advertisedOptions: menu)
    }
    static func normalizedIdentity(_ value: String) -> String? {
        let text = value.replacingOccurrences(of: "-", with: "").lowercased()
        guard text.utf8.count == 32, text.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }), text.contains(where: { $0 != "0" }) else { return nil }
        return text
    }
    private static func controllerIdentity(_ handle: io_registry_entry_t) -> String? {
        var current = handle
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }
        for _ in 0..<12 {
            var name = [CChar](repeating: 0, count: 128)
            if IOObjectGetClass(current, &name) == KERN_SUCCESS {
                let cls = String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if cls == "AppleHPMDevice" || cls.hasPrefix("AppleHPMDeviceHAL") {
                    guard let value = IORegistryEntryCreateCFProperty(current, "UUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String else { return nil }
                    return normalizedIdentity(value)
                }
            }
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            IOObjectRelease(current)
            current = parent
        }
        return nil
    }
    private static func number(_ raw: Any?) -> Double? {
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        let result = value.doubleValue
        return result.isFinite ? result : nil
    }
    private static func integer(_ raw: Any?) -> Int? {
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: value)
    }
    private static func unsigned(_ raw: Any?) -> UInt64? {
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return UInt64(exactly: value)
    }
    static func signedCurrent(_ raw: Any?) -> Double? {
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        if let signed = Int64(exactly: value) { return Double(signed) }
        if let unsigned = UInt64(exactly: value) { return Double(Int64(bitPattern: unsigned)) }
        return nil
    }
    private static func product(_ a: Double?, _ b: Double?) -> Double? {
        guard let a, let b else { return nil }
        let value = a * b
        return value.isFinite ? value : nil
    }
}
