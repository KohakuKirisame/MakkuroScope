// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Darwin

private struct SiliconBinding {
    let key: SiliconChannelKey
    let component: String
    let tier: String
    let unit: String
    let energy: Bool
}

private struct SiliconCounter {
    let states: [SiliconState]
    let energy: Int64?
}

private struct SiliconFrame {
    let counters: [SiliconChannelKey: SiliconCounter]
    let continuous: Double
    let awake: Double
}

/// Own in one actor or queue. Every call performs one read without sleeping; the first establishes a baseline.
public final class SiliconSampler {
    private let api: SiliconIOReportAPI?
    private var subscription: CFTypeRef?
    private var channels: CFMutableDictionary?
    private var bindings: [SiliconBinding] = []
    private var groupNames: [String: String] = [:]
    private var tables: [String: [Double]] = [:]
    private var baseline: SiliconFrame?
    private var baselineStatus = "Baseline established"
    private var initializationStatus = "IOReport unavailable"
    private var clockScale = 1e-9
    private var cpuComplete = true
    private var incompleteGroups = Set<String>()
    private let osMajor: Int
    private let processor = SiliconRegistry.brand()

    public init() {
        osMajor = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        #if arch(arm64)
        api = SiliconIOReportAPI()
        #else
        api = nil
        #endif
        var timebase = mach_timebase_info_data_t()
        if mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 {
            clockScale = Double(timebase.numer) / Double(timebase.denom) * 1e-9
        }
        guard let api, let catalog = api.copyChannels(0, 0)?.takeRetainedValue(),
              let offered = (catalog as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return }
        tables = SiliconRegistry.frequencyTables(chip: processor)
        let complexes = offered.compactMap { channel -> String? in
            let value = channel as CFDictionary
            guard api.string(api.group, value) == "CPU Stats",
                  api.string(api.subgroup, value) == "CPU Complex Performance States" else { return nil }
            let name = api.string(api.name, value)
            return name.range(of: #"^(DIE_\d+_)?([EMP]CPU\d*|[EP]ACC\d*)$"#, options: .regularExpression) != nil ? name : nil
        }.sorted { $0.count > $1.count }
        var selected: [NSDictionary] = []
        var clusterIDs: [String: String] = [:]
        var nextCluster: [String: Int] = [:]

        for channel in offered {
            let value = channel as CFDictionary
            let group = api.string(api.group, value)
            let subgroup = api.string(api.subgroup, value)
            let name = api.string(api.name, value)
            let unit = api.string(api.unit, value)
            var component: String?
            var tier = ""
            var energy = false
            if group == "CPU Stats", subgroup == "CPU Core Performance States" {
                guard let kind = ["E", "M", "P"].first(where: { name.contains("\($0)CPU") }),
                      let cluster = complexes.first(where: { complex in
                          guard name.hasPrefix(complex) else { return false }
                          return String(name.dropFirst(complex.count)).range(of: #"^(\d+|_CPU\d+|_[EMP]CPU\d+)$"#, options: .regularExpression) != nil
                      }) else { cpuComplete = false; continue }
                tier = kind.lowercased()
                let identity = "\(tier):\(cluster)"
                if clusterIDs[identity] == nil {
                    let index = nextCluster[tier, default: 0]
                    let id = "\(tier)\(index)"
                    nextCluster[tier] = index + 1
                    clusterIDs[identity] = id
                    groupNames[id] = kind == "E" ? "Efficiency · E\(index)" : "\(kind)CPU cluster \(index)"
                }
                component = clusterIDs[identity]
            } else if group == "GPU Stats", subgroup == "GPU Performance States", name == "GPUPH" {
                component = "gpu"
                tier = "gpu"
            } else if Self.isANEStates(group: group, subgroup: subgroup, name: name, unit: unit) {
                component = "ane"
                tier = "ane"
            } else if [14, 15, 26].contains(osMajor), group == "Energy Model" {
                if name == "CPU Energy" || name.range(of: #"^DIE_\d+_CPU Energy$"#, options: .regularExpression) != nil { component = "cpu" }
                if name == "GPU Energy" { component = "gpu" }
                if name.range(of: #"^ANE\d*(_\d+)?$"#, options: .regularExpression) != nil { component = "ane" }
                energy = true
            }
            guard let component else { continue }
            selected.append(channel)
            bindings.append(SiliconBinding(key: api.key(value), component: component, tier: tier, unit: unit, energy: energy))
        }
        if osMajor == 27 {
            for channel in SiliconCLPC.channels(major: osMajor) {
                let value = channel as CFDictionary
                selected.append(channel)
                bindings.append(SiliconBinding(key: api.key(value), component: api.string(api.name, value), tier: "", unit: "nJ", energy: true))
            }
        } else if [14, 15, 26].contains(osMajor) {
            // Legacy cluster energy is only accepted when its name identifies one observed complex.
            for channel in offered {
                let value = channel as CFDictionary
                guard api.string(api.group, value) == "Energy Model" else { continue }
                let name = api.string(api.name, value)
                let matches = clusterIDs.filter { $0.key.split(separator: ":", maxSplits: 1).last.map(String.init) == name }
                guard matches.count == 1, let component = matches.first?.value else { continue }
                selected.append(channel)
                bindings.append(SiliconBinding(key: api.key(value), component: component, tier: "", unit: api.string(api.unit, value), energy: true))
            }
        }
        // The same driver/report may appear twice in a catalog. Never double count it.
        let counts = Dictionary(grouping: bindings, by: \.key).mapValues(\.count)
        for binding in bindings where counts[binding.key] != 1 && !binding.energy {
            incompleteGroups.insert(binding.component)
            if groupNames[binding.component] != nil { cpuComplete = false }
        }
        bindings.removeAll { counts[$0.key] != 1 }
        selected.removeAll { counts[api.key($0 as CFDictionary)] != 1 }
        guard !selected.isEmpty else { initializationStatus = "No supported Apple Silicon channels"; return }
        let request = (catalog as NSDictionary).mutableCopy() as! NSMutableDictionary
        request["IOReportChannels"] = selected
        var subscribed: Unmanaged<CFMutableDictionary>?
        let token = api.subscribe(nil, request as CFMutableDictionary, &subscribed, 0, nil)
        guard let token, let subscribed else {
            token?.release()
            subscribed?.release()
            initializationStatus = "IOReport subscription unavailable"
            return
        }
        subscription = token.takeRetainedValue()
        channels = subscribed.takeRetainedValue()
        initializationStatus = "Ready"
    }

    deinit {
        // Release subscription objects while the dynamically loaded API is still alive.
        subscription = nil
        channels = nil
    }

    public func reset() {
        baseline = nil
        baselineStatus = "Baseline reset"
    }

    public func sample() -> SiliconReport {
        guard let frame = capture() else {
            baseline = nil
            return report(status: initializationStatus == "Ready" ? "IOReport sample unavailable" : initializationStatus)
        }
        let previous = baseline
        baseline = frame
        guard let previous else {
            let status = baselineStatus
            baselineStatus = "Baseline established"
            return report(status: status)
        }
        let seconds = frame.continuous - previous.continuous
        let awake = frame.awake - previous.awake
        guard seconds > 0, seconds.isFinite, awake >= 0, abs(seconds - awake) < 0.25 else {
            return report(status: "Baseline reset after sleep or clock discontinuity")
        }
        var residencies: [String: [SiliconResidency?]] = [:]
        var energies: [String: [Double?]] = [:]
        var counterReset = false
        for binding in bindings {
            let before = previous.counters[binding.key]
            let after = frame.counters[binding.key]
            if binding.energy {
                let value: Double?
                if let before = before?.energy, let after = after?.energy {
                    if after < before { counterReset = true }
                    value = SiliconMath.watts(previous: before, current: after, unit: binding.unit, seconds: seconds)
                } else { value = nil }
                energies[binding.component, default: []].append(value)
            } else {
                var value: SiliconResidency?
                if let before, let after {
                    let frequencies = binding.tier == "ane"
                        ? Self.namedFrequencies(after.states)
                        : SiliconMath.frequencies(states: after.states, table: tables[binding.tier] ?? [], gpu: binding.tier == "gpu")
                    value = SiliconMath.residency(previous: before.states, current: after.states, frequencies: frequencies)
                    let old = Dictionary(grouping: before.states, by: \.name)
                    if after.states.contains(where: { state in old[state.name]?.first.map { state.ticks < $0.ticks } == true }) { counterReset = true }
                }
                residencies[binding.component, default: []].append(value)
            }
        }
        let clusters = groupNames.keys.sorted().flatMap { residencies[$0] ?? [] }
        for group in incompleteGroups { residencies[group] = [nil] }
        residencies["cpu"] = cpuComplete ? clusters : [nil]
        let activity = residencies.mapValues { SiliconMath.aggregate($0) }
        let power = energies.mapValues { values -> Double? in
            guard !values.isEmpty, values.allSatisfy({ $0 != nil }) else { return nil }
            return values.compactMap { $0 }.reduce(0, +)
        }
        let anyReading = activity.values.contains { $0 != nil } || power.values.contains { $0 != nil }
        let status = counterReset ? "Affected readings unavailable after a counter reset" : (anyReading ? "Sampled" : "Supported channels unavailable")
        return report(status: status, seconds: seconds, activity: activity, power: power)
    }

    private func capture() -> SiliconFrame? {
        guard let api, let subscription, let channels else { return nil }
        let begin = Double(mach_continuous_time()) * clockScale
        let awakeBegin = Double(mach_absolute_time()) * clockScale
        guard let sample = api.sample(subscription, channels, nil)?.takeRetainedValue(),
              let values = (sample as NSDictionary)["IOReportChannels"] as? [NSDictionary] else { return nil }
        let end = Double(mach_continuous_time()) * clockScale
        let awakeEnd = Double(mach_absolute_time()) * clockScale
        let requested = Dictionary(uniqueKeysWithValues: bindings.map { ($0.key, $0) })
        var counters: [SiliconChannelKey: SiliconCounter] = [:]
        var duplicate = Set<SiliconChannelKey>()
        for channel in values {
            let value = channel as CFDictionary
            let key = api.key(value)
            guard let binding = requested[key] else { continue }
            if counters[key] != nil { duplicate.insert(key); continue }
            if binding.energy {
                counters[key] = SiliconCounter(states: [], energy: api.integer(value, 0))
            } else {
                let count = api.stateCount(value)
                guard count > 0, count <= 256 else { continue }
                var states: [SiliconState] = []
                for index in 0..<count {
                    guard let name = api.stateName(value, index)?.takeUnretainedValue() else { break }
                    states.append(SiliconState(name: name as String, ticks: api.residency(value, index)))
                }
                if states.count == Int(count) { counters[key] = SiliconCounter(states: states, energy: nil) }
            }
        }
        for key in duplicate { counters.removeValue(forKey: key) }
        return SiliconFrame(counters: counters, continuous: (begin + end) / 2, awake: (awakeBegin + awakeEnd) / 2)
    }

    private func report(status: String, seconds: Double? = nil, activity: [String: SiliconResidency?] = [:], power: [String: Double?] = [:]) -> SiliconReport {
        let order = ["cpu"] + groupNames.keys.sorted() + ["gpu", "ane"]
        let groups = order.map { id in
            let residency = activity[id] ?? nil
            let hasStates = bindings.contains { !$0.energy && ($0.component == id || (id == "cpu" && groupNames[$0.component] != nil)) }
            let hasEnergy = bindings.contains { $0.energy && $0.component == id }
            var source: [String] = []
            source.append(hasStates ? "IOReport active residency / total residency" : "Native active-residency channel unavailable")
            source.append(id == "ane" ? "Active frequency requires explicit driver frequency labels" : "Active-time weighted frequency from pmgr DVFS states")
            if hasEnergy {
                source.append(osMajor == 27 ? "AppleCLPC firmware energy model (nJ difference / elapsed seconds)" : "IOReport Energy Model (energy difference / elapsed seconds)")
            } else { source.append("Power unavailable from the selected energy source") }
            let channels = bindings.filter { !$0.energy && groupNames[$0.component] != nil && (id == "cpu" || $0.component == id) }
            let count = channels.isEmpty || (id == "cpu" && !cpuComplete) || incompleteGroups.contains(id) ? nil : channels.count
            return SiliconGroup(id: id, name: groupNames[id] ?? ["cpu": "CPU", "gpu": "GPU", "ane": "Neural Engine"][id] ?? id,
                coreCount: count, utilizationPercent: residency?.utilization, frequencyMHz: residency?.frequency, watts: power[id] ?? nil, source: source.joined(separator: " · "))
        }
        return SiliconReport(groups: groups, processor: processor.isEmpty ? nil : processor, status: status, intervalSeconds: seconds)
    }

    /// Only time-residency performance channels qualify. Bandwidth histograms and throttle events do not.
    static func isANEStates(group: String, subgroup: String, name: String, unit: String) -> Bool {
        let owner = group.uppercased()
        let states = subgroup.lowercased()
        let timeUnit = ["24Mticks", "ns", "us", "ms", "s"].contains(unit)
        return timeUnit && ["ANE", "ANE STATS"].contains(owner)
            && (states == "ane performance states" || states == "performance states")
            && name.uppercased().hasPrefix("ANE")
    }

    static func namedFrequencies(_ states: [SiliconState]) -> [String: Double] {
        var values: [String: Double] = [:]
        for state in states {
            let label = state.name.trimmingCharacters(in: .whitespaces)
            for (suffix, scale) in [("GHz", 1e3), ("MHz", 1.0), ("kHz", 1e-3), ("Hz", 1e-6)] {
                if label.hasSuffix(suffix), let value = Double(label.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)), value > 0, value.isFinite {
                    values[state.name] = value * scale
                    break
                }
            }
        }
        return values
    }
}
