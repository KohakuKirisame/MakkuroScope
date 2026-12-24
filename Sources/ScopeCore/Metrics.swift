// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Calcifer
import Susuwatari

/// Common units and stable selectors for the two native presentations and the terminal.
public struct Metric: Identifiable, Encodable, Equatable, Sendable {
    public enum Unit: String, Encodable, Sendable {
        case percent = "%"
        case bytes = "B"
        case throughput = "B/s"
        case frequency = "MHz"
        case temperature = "°C"
        case power = "W"
        case voltage = "V"
        case fans = "RPM"
        case capacity = "mAh"
        case cycles = "cycles"

        public func formatted(_ amount: Double?, compact: Bool = false) -> String {
            guard let amount, amount.isFinite else { return "—" }
            let space = compact ? "" : " "
            switch self {
            case .bytes, .throughput:
                let base = self == .bytes ? 1024.0 : 1000.0
                let prefix = self == .bytes ? ["B", "KiB", "MiB", "GiB", "TiB"] : ["B/s", "kB/s", "MB/s", "GB/s", "TB/s"]
                var n = amount, i = 0
                while abs(n) >= base && i < prefix.count - 1 { i += 1; n /= base }
                return String(format: i == 0 ? "%.0f" : "%.1f", n) + space + prefix[i]
            case .percent: return String(format: compact ? "%.0f%%" : "%.1f%%", amount)
            case .temperature: return String(format: compact ? "%.0f°" : "%.1f °C", amount)
            case .power, .voltage: return String(format: compact ? "%.1f" : "%.2f", amount) + space + rawValue
            case .frequency, .fans, .capacity: return String(format: "%.0f", amount) + space + rawValue
            case .cycles: return String(format: "%.0f", amount)
            }
        }
    }

    public let id: String
    public let name: String
    public let shortName: String
    public let unit: Unit
    public let value: Double?
    public let section: String

    public var unavailable: Metric {
        .init(id: id, name: name, shortName: shortName, unit: unit, value: nil, section: section)
    }

    public var text: String { unit.formatted(value) }
    public var compactText: String { shortName + " " + unit.formatted(value, compact: true) }

    public static let overviewDefaults = ["cpu", "gpu", "memory", "battery"]
    public static let terminalDefaults = [
        "cpu", "gpu", "ane.watts", "memory", "disk.read", "disk.write", "network.in", "network.out"
    ]
}

extension Susuwatari.Port {
    /// Keep metric selectors available while the slot is empty or the link is down.
    public var trafficMetrics: [Metric] {
        let prefix = "\(kind.rawValue.lowercased()).\(number)."
        switch kind {
        case .sdxc:
            var read, write: Double?
            if case .storage(let input, let output) = traffic { read = input; write = output }
            return [.init(id: prefix + "read", name: id + " · Card read", shortName: "SD\(number) R",
                          unit: .throughput, value: read, section: "Storage"),
                    .init(id: prefix + "write", name: id + " · Card write", shortName: "SD\(number) W",
                          unit: .throughput, value: write, section: "Storage")]
        case .ethernet:
            var received, sent: Double?
            if case .network(let input, let output) = traffic { received = input; sent = output }
            return [.init(id: prefix + "in", name: id + " · Received", shortName: "Eth\(number) ↓",
                          unit: .throughput, value: received, section: "Network"),
                    .init(id: prefix + "out", name: id + " · Sent", shortName: "Eth\(number) ↑",
                          unit: .throughput, value: sent, section: "Network")]
        default: return []
        }
    }
}

extension Snapshot {
    public var metrics: [Metric] {
        var items: [Metric] = []
        func add(_ section: String, _ key: String, _ title: String, _ short: String,
                 _ unit: Metric.Unit, _ value: Double?) {
            items.append(.init(id: key, name: title, shortName: short, unit: unit, value: value, section: section))
        }
        for group in silicon.groups {
            let code = group.id.uppercased()
            add("Silicon", group.id, group.name + " use", code, .percent, group.utilizationPercent)
            add("Silicon", group.id + ".mhz", group.name + " frequency", code, .frequency, group.frequencyMHz)
            add("Silicon", group.id + ".watts", group.name + " power", code, .power, group.watts)
        }

        let memoryPercent = system.memoryUsedBytes.flatMap { used in
            physicalMemoryBytes > 0 ? Double(used) * 100 / Double(physicalMemoryBytes) : nil
        }
        add("Memory", "memory", "Memory use", "RAM", .percent, memoryPercent)
        add("Memory", "memory.used", "Used memory", "RAM", .bytes, system.memoryUsedBytes.map { Double($0) })
        add("Memory", "compressed", "Compressed memory", "Comp", .bytes, system.compressedBytes.map { Double($0) })
        add("Memory", "swap", "Swap used", "Swap", .bytes, system.swapUsedBytes.map { Double($0) })
        add("Storage", "disk.free", "Startup volume free", "Free", .bytes, system.diskFreeBytes.map { Double($0) })
        add("Storage", "disk.read", "Disk read", "Read", .throughput, system.diskReadBps)
        add("Storage", "disk.write", "Disk write", "Write", .throughput, system.diskWriteBps)
        add("Network", "network.in", "Network received", "↓", .throughput, system.receivedBps)
        add("Network", "network.out", "Network sent", "↑", .throughput, system.sentBps)
        items += (ports ?? []).flatMap(\.trafficMetrics)
        add("Power", "battery", "Battery level", "Bat", .percent, power?.batteryPercent.map { Double($0) })
        add("Power", "battery.charge.watts", "Battery charging power", "Charge", .power, power?.chargingWatts)
        if let pack = power?.battery, pack.installed == true {
            add("Power", "battery.health", "Full / design capacity", "Health", .percent, pack.healthPercent)
            add("Power", "battery.cycles", "Cycles", "Cycles", .cycles, pack.cycleCount.map(Double.init))
            add("Power", "battery.full", "Full charge capacity", "Full", .capacity, pack.fullChargeCapacityMAh.map(Double.init))
            add("Power", "battery.remaining", "Remaining capacity", "Remaining", .capacity, pack.remainingCapacityMAh.map(Double.init))
        }
        let total = sensors?.first { $0.key == "PSTR" && $0.kind == .power }?.value
        add("Power", "system.consumption.watts", "System power", "System", .power, total)
        for channel in power?.channels ?? [] {
            add("Power", "power." + channel.id.replacingOccurrences(of: " ", with: "-"), channel.title,
                channel.id == "battery-net" ? "Bat" : channel.id == "system-input" ? "DC" : channel.title,
                .power, channel.watts)
        }
        for reading in sensors ?? [] {
            let unit: Metric.Unit = switch reading.kind {
            case .temperature: .temperature
            case .power: .power
            case .voltage: .voltage
            case .fan: .fans
            }
            add("SMC " + reading.kind.rawValue, reading.id, reading.name + " · " + reading.key,
                reading.key, unit, reading.value)
        }
        return items
    }
}

public enum ProcessOrder: String, CaseIterable, Sendable {
    case cpu, memory, gpu, power, energy, name, pid

    public var title: String {
        switch self {
        case .cpu: "CPU %"
        case .memory: "Memory"
        case .gpu: "GPU ms/s"
        case .power: "CPU W"
        case .energy: "CPU J"
        case .name: "Name"
        case .pid: "PID"
        }
    }

    public func value(_ p: ProcessReading) -> Double? {
        switch self {
        case .cpu: p.cpuPercent
        case .memory: p.memoryBytes.map { Double($0) }
        case .gpu: p.gpuTimeMillisecondsPerSecond
        case .power: p.watts
        case .energy: p.cpuEnergyJoules
        case .name: nil
        case .pid: Double(p.pid)
        }
    }

    public func ordered(_ rows: [ProcessReading], filter: String, ascending: Bool = false,
                        measuredOnly: Bool = false) -> [ProcessReading] {
        let needle = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter {
            (!measuredOnly || self == .name || value($0) != nil) &&
            (needle.isEmpty || $0.name.localizedCaseInsensitiveContains(needle) || String($0.pid).contains(needle))
        }.sorted { a, b in
            if self == .name {
                let order = a.name.localizedCaseInsensitiveCompare(b.name)
                if order != .orderedSame { return order == (ascending ? .orderedAscending : .orderedDescending) }
            } else {
                let x = value(a), y = value(b)
                if x == nil && y != nil { return false }
                if x != nil && y == nil { return true }
                if let x, let y, x != y { return ascending ? x < y : x > y }
            }
            return a.pid < b.pid
        }
    }
}
