// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Observation
import Calcifer
import GriefSeed
import Homura
import Hikaridama
import ScopeCore

@Observable @MainActor
final class Monitor {
    let flight = FlightCenter()
    let usage = UsageModel()
    let interfaceSharing = InterfaceSharingModel()
    private(set) var snapshot: Snapshot?
    private(set) var refreshing = false
    private(set) var copyLabel = "Copy JSON"
    private(set) var trends: [String: Trend] = [:]
    private(set) var channels: [String: PowerChannel] = [:]
    private(set) var resistance = ChargingPath()
    private(set) var cables = CableHistory()
    private(set) var archiveIssue: String?
    var page: InspectorPage = .overview {
        didSet {
            if page != oldValue && (page == .processes || oldValue == .processes) {
                refresh(inventory: false)
            }
        }
    }
    var appActive = false
    var settingsPane: SettingsPane = .appearance
    var inspectorVisible = false {
        didSet {
            if page == .processes && inspectorVisible != oldValue { refresh(inventory: false) }
        }
    }
    var windowPins = UserDefaults.standard.stringArray(forKey: "windowPins") ?? Metric.overviewDefaults {
        didSet { UserDefaults.standard.set(windowPins, forKey: "windowPins") }
    }
    var panelPins = UserDefaults.standard.stringArray(forKey: "panelPins") ?? ["cpu", "memory"] {
        didSet { UserDefaults.standard.set(panelPins, forKey: "panelPins") }
    }
    var statusPins = UserDefaults.standard.stringArray(forKey: "statusPins") ?? [] {
        didSet {
            UserDefaults.standard.set(statusPins, forKey: "statusPins")
            updateStatus?()
        }
    }
    private(set) var metrics: [Metric] = []
    private(set) var tracks: [String: Trend] = [:]
    var updateStatus: (() -> Void)?
    private var sampler = SnapshotSampler(pollInventory: false)
    private var wantsProcesses: Bool { page == .processes && inspectorVisible }
    var portID: String?
    private var pendingInventory = false
    private var paused = false
    private var generation = 0
    private var lastSave = Date.distantPast
    private let archive = URL.applicationSupportDirectory.appending(path: "MakkuroScope/Cables.json")

    init() {
        if FileManager.default.fileExists(atPath: archive.path) {
            do {
                let profiles = try JSONDecoder().decode([CableProfile].self, from: Data(contentsOf: archive))
                cables = CableHistory(profiles: profiles)
            } catch {
                archiveIssue = "Could not read the cable library. The original file is preserved."
            }
        }
    }

    func refresh(inventory: Bool = true) {
        guard !paused else { return }
        guard !refreshing else {
            if inventory { pendingInventory = true }
            return
        }
        refreshing = true
        let expected = generation
        let includeProcesses = wantsProcesses
        let source = sampler
        let pins = windowPins + panelPins + statusPins + Array(PetPreferences.shared.activePins)
        let sensorKeys: Set<String>? = inspectorVisible || flight.needsTemperatures ? nil : Set(pins.compactMap {
            $0 == "system.consumption.watts" ? "PSTR" : $0.hasPrefix("smc.") ? String($0.dropFirst(4)) : nil
        })
        Task {
            let reading = await source.capture(inventory: inventory, includeProcesses: includeProcesses,
                                               sensorKeys: sensorKeys)
            if !paused && generation == expected { observe(reading) }
            refreshing = false
            if pendingInventory || wantsProcesses != includeProcesses {
                let scan = pendingInventory
                pendingInventory = false
                refresh(inventory: scan)
            }
        }
    }

    private func observe(_ reading: Snapshot) {
        let time = reading.capturedAt
        let prior = cables.current.mapValues(\.id)
        cables.observe(reading.ports ?? [], at: time, displays: reading.displays)
        if let id = resistance.portID, prior[id] != cables.current[id]?.id { resistance = ChargingPath() }
        resistance.observe(power: reading.power)
        if time.timeIntervalSince(lastSave) >= 30 || prior != cables.current.mapValues(\.id) {
            saveProfiles()
        }
        var values: [String: Double] = [:]
        for channel in reading.power?.channels ?? [] {
            channels[channel.id] = channel
            values[channel.id] = channel.watts
        }
        values["battery-level"] = reading.power?.batteryPercent.map(Double.init)
        values["battery-temperature"] = reading.power?.battery?.temperatureCelsius
        for key in Set(trends.keys).union(values.keys) {
            trends[key, default: Trend()].append(values[key], at: time)
        }
        metrics = reading.metrics
        let selected = Set(windowPins + panelPins + statusPins)
        flight.observe(reading, pins: selected)
        usage.observe(reading)
        interfaceSharing.observe()
        let tracked = metrics.filter { !$0.id.hasPrefix("smc.") || selected.contains($0.id) }
        let active = Set(tracked.map(\.id))
        for key in Array(tracks.keys) where !active.contains(key) { tracks[key] = nil }
        for item in tracked { tracks[item.id, default: Trend()].append(item.value, at: time) }
        snapshot = reading
        updateStatus?()
    }

    func resetTrends() {
        trends.removeAll()
        channels.removeAll()
        resistance = ChargingPath()
        refresh()
    }

    func pause(forSleep: Bool = true) {
        if forSleep { flight.lifecycle(sleeping: true) }
        generation += 1
        paused = true
        sampler = SnapshotSampler(pollInventory: false)
        for key in Array(tracks.keys) { tracks[key]?.append(nil, at: .now) }
        for key in Array(trends.keys) { trends[key]?.append(nil, at: .now) }
        resistance = ChargingPath()
        cables.stopObserving()
        saveProfiles()
    }

    func resume() {
        flight.lifecycle(sleeping: false)
        paused = false
        refresh()
    }

    func updateProfiles(_ update: (inout CableHistory) -> Void) {
        guard archiveIssue == nil else { return }
        update(&cables)
        saveProfiles()
    }

    private func saveProfiles() {
        guard cables.changed, archiveIssue == nil else { return }
        do {
            try FileManager.default.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(cables.profiles).write(to: archive, options: .atomic)
            cables.markSaved()
            lastSave = .now
        } catch { archiveIssue = "Could not save cable history. Check access to Application Support." }
    }

    func copyJSON() {
        guard let snapshot else { return }
        do {
            let json = try snapshot.json()
            NSPasteboard.general.clearContents()
            copyLabel = NSPasteboard.general.setString(json, forType: .string) ? "Copied" : "Copy failed"
        } catch { copyLabel = "Encoding failed" }
        Task {
            try? await Task.sleep(for: .seconds(2))
            copyLabel = "Copy JSON"
        }
    }
}
