// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Susuwatari
import GriefSeed

/// One continuously observed attachment. Device lifetime counters are never charged
/// to the current cable. Negative deltas mark a new counter epoch.
public struct ConnectionRecord: Identifiable, Codable, Sendable {
    public let id: UUID
    public let portID: String
    public let started: Date
    public private(set) var lastSeen: Date
    public private(set) var maxima: [String: Double] = [:]
    public private(set) var capabilities: [HardwareField] = []
    public private(set) var increments: [String: UInt64] = [:]
    public var resistanceMilliohms: Double?

    public var failures: UInt64? {
        guard !increments.isEmpty else { return nil }
        return increments.values.reduce(0) { partial, delta in
            let sum = partial.addingReportingOverflow(delta)
            return sum.overflow ? UInt64.max : sum.partialValue
        }
    }

    public var speedLabel: String {
        maxima.keys.sorted().compactMap { key in
            maxima[key].map { String(format: "%@ %g Gb/s", key, $0) }
        }.joined(separator: " · ")
    }

    init(port: Susuwatari.Port, time: Date, displays: DisplayInventory?) {
        id = UUID()
        portID = port.id
        started = time
        lastSeen = time
        update(port: port, previous: nil, time: time, displays: displays)
    }

    mutating func update(port: Susuwatari.Port, previous: Susuwatari.Port?, time: Date, displays: DisplayInventory?) {
        lastSeen = time
        if let previous {
            func add(_ name: String, _ old: UInt64?, _ new: UInt64?) {
                guard let old, let new, new >= old else { return }
                let sum = increments[name, default: 0].addingReportingOverflow(new - old)
                increments[name] = sum.overflow ? UInt64.max : sum.partialValue
            }
            add("Overcurrent", previous.overcurrentCount, port.overcurrentCount)
            add("Errors", previous.health?.errorCount, port.health?.errorCount)
            add("Resets", previous.health?.resetCount, port.health?.resetCount)
            add("Unexpected disconnects", previous.health?.unexpectedDisconnectCount, port.health?.unexpectedDisconnectCount)
            for (key, value) in port.health?.rootFaults ?? [:] {
                add(key, previous.health?.rootFaults[key], value)
            }
        }
        guard port.connected == true else { return }
        if let cable = port.cable { capabilities = cable.fields.filter { $0.value != nil } }
        // Keep only observed operating modes. No monitor, adapter or network identifiers.
        if let wired = port.ethernet, let medium = wired.activeMedia {
            capabilities = [HardwareField("Active Ethernet mode", medium)]
        }
        if port.kind == .hdmi, let panels = displays?.screens?.filter({ $0.route?.port == port.id }),
           panels.count == 1, let panel = panels.first, let mode = panel.mode {
            capabilities = [HardwareField("Observed display mode", mode.label)]
            if let hdr = panel.hdrEnabled {
                capabilities.append(HardwareField("HDR output mode", hdr ? "Enabled" : "Disabled"))
            }
        }
        for link in port.links where link.active == true {
            guard let rate = link.negotiatedGbps, rate.isFinite, rate > 0 else { continue }
            maxima[link.protocolName] = max(rate, maxima[link.protocolName] ?? rate)
        }
    }
}

public struct CableProfile: Identifiable, Codable, Sendable {
    public let id: UUID
    public var name: String
    fileprivate let identity: String?
    public fileprivate(set) var records: [ConnectionRecord]
    public var stability: Stability { Stability(failureCounts: records.compactMap(\.failures)) }
    public var latest: ConnectionRecord? { records.last }
}

public struct CableHistory: Sendable {
    public private(set) var profiles: [CableProfile]
    private var last: [String: Susuwatari.Port] = [:]
    private var completed: [String: [ConnectionRecord]] = [:]
    public private(set) var current: [String: ConnectionRecord] = [:]
    private var detachedAt: [String: Date] = [:]
    public private(set) var quickReconnects: [String: Int] = [:]
    private var assignments: [String: UUID] = [:]
    public private(set) var changed = false

    public init(profiles: [CableProfile] = []) { self.profiles = profiles }

    public func assigned(to id: String) -> CableProfile? {
        profiles.first { $0.id == assignments[id] }
    }

    public func stability(portID: String) -> Stability {
        var records = completed[portID] ?? []
        if let active = current[portID] { records.append(active) }
        return Stability(failureCounts: records.compactMap(\.failures))
    }

    public mutating func observe(_ inventory: [Susuwatari.Port], at time: Date, displays: DisplayInventory? = nil,
                                 expectedInterval: TimeInterval = SamplingInterval.standard) {
        let maximumGap = SamplingInterval.maximumGap(for: expectedInterval)
        let ports = inventory.filter { $0.kind.acceptsCable }
        let identifiers = Dictionary(grouping: ports.filter { $0.connected == true }
            .compactMap { $0.cable?.profileKey }, by: { $0 })
        let visible = Set(ports.map(\.id))
        for id in Array(current.keys) where !visible.contains(id) { finish(id) }
        for port in ports {
            let id = port.id
            let key = port.cable?.profileKey
            let unique = key.map { identifiers[$0]?.count == 1 } ?? false
            if key != nil && !unique { assignments[id] = nil }
            if var record = current[id], let prior = last[id] {
                let elapsed = time.timeIntervalSince(record.lastSeen)
                let continuous = (0...maximumGap).contains(elapsed) && port.connected != nil
                let replaced = port.connected == true && (
                    prior.sessionKey != port.sessionKey || prior.connectionCount != port.connectionCount ||
                    prior.cable?.profileKey != key
                )
                if continuous && !replaced {
                    record.update(port: port, previous: prior, time: time, displays: displays)
                    current[id] = record
                    saveCurrent(id)
                }
                if continuous && port.connected == false { detachedAt[id] = time }
                if !continuous || replaced || port.connected != true { finish(id) }
            }
            guard port.connected == true else { continue }
            if current[id] == nil {
                if let disconnected = detachedAt.removeValue(forKey: id),
                   (0...5).contains(time.timeIntervalSince(disconnected)) {
                    quickReconnects[id, default: 0] += 1
                }
                current[id] = ConnectionRecord(port: port, time: time, displays: displays)
            }
            last[id] = port
            if unique, let key, assignments[id] == nil {
                let matches = profiles.filter { $0.identity == key }
                if matches.count == 1 {
                    assignments[id] = matches[0].id
                    saveCurrent(id)
                }
            }
        }
    }

    public mutating func stopObserving() {
        detachedAt.removeAll()
        for id in Array(current.keys) { finish(id) }
    }

    public mutating func markSaved() { changed = false }

    public mutating func create(portID: String, name: String) {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, current[portID] != nil, assignments[portID] == nil else { return }
        let key = last[portID]?.cable?.profileKey
        let single = key != nil && last.values.filter { $0.cable?.profileKey == key }.count == 1
        let profile = CableProfile(id: UUID(), name: label, identity: single ? key : nil, records: [])
        profiles.append(profile)
        assignments[portID] = profile.id
        saveCurrent(portID)
    }

    public func availableProfiles(for portID: String) -> [CableProfile] {
        guard let kind = last[portID]?.kind else { return [] }
        return profiles.filter { profile in
            profile.identity == nil && !assignments.values.contains(profile.id) &&
                profile.latest?.portID.hasPrefix(kind.rawValue + " ") == true
        }
    }

    public mutating func attach(_ profile: UUID, to portID: String) {
        guard current[portID] != nil, assignments[portID] == nil,
              availableProfiles(for: portID).contains(where: { $0.id == profile }) else { return }
        assignments[portID] = profile
        saveCurrent(portID)
    }

    public mutating func rename(_ profile: UUID, to name: String) {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, let i = profiles.firstIndex(where: { $0.id == profile }) else { return }
        profiles[i].name = label
        changed = true
    }

    public mutating func remove(_ profile: UUID) {
        profiles.removeAll { $0.id == profile }
        assignments = assignments.filter { $0.value != profile }
        changed = true
    }

    public mutating func setResistance(_ value: Double?, for id: String) {
        guard last[id]?.kind.usesAccessoryManager == true else { return }
        current[id]?.resistanceMilliohms = value
        saveCurrent(id)
    }

    private mutating func finish(_ id: String) {
        assignments[id] = nil
        last[id] = nil
        if let record = current.removeValue(forKey: id) {
            var records = completed[id] ?? []
            records.append(record)
            completed[id] = Array(records.suffix(100))
        }
    }

    private mutating func saveCurrent(_ id: String) {
        guard let record = current[id], let profile = assignments[id],
              let i = profiles.firstIndex(where: { $0.id == profile }) else { return }
        if profiles[i].records.last?.id == record.id { profiles[i].records.removeLast() }
        profiles[i].records.append(record)
        if profiles[i].records.count > 200 { profiles[i].records.removeFirst() }
        changed = true
    }
}
