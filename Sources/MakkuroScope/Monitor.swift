// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Observation
import Calcifer
import GriefSeed
import Homura
import Hikaridama
import ScopeCore
import Susuwatari
import Dango

struct PortOption: Identifiable, Equatable {
    let id: String
    let kind: Susuwatari.Port.Kind
}

struct SensorOption: Identifiable, Equatable {
    let id: String
    let key: String
    let name: String
    let kind: SensorReading.Kind
    let inferred: Bool

    init(_ sensor: SensorReading) {
        id = sensor.id
        key = sensor.key
        name = sensor.name
        kind = sensor.kind
        inferred = sensor.inferred
    }
}

/// Keep menu choices and the identity of a reading stable as the value changes.
@MainActor @Observable
final class MetricValue {
    let unit: Metric.Unit
    var value: Double?
    var text: String { unit.formatted(value) }

    init(_ metric: Metric) { unit = metric.unit; value = metric.value }
}

@Observable @MainActor
final class Monitor {
    let flight = FlightCenter()
    let usage = UsageModel(sendOnLaunch: FirstRunView.completed)
    let interfaceSharing = InterfaceSharingModel()
    private(set) var snapshot: Snapshot?
    private(set) var macOSVersion: String?
    private(set) var portOptions: [PortOption] = []
    private(set) var sensorOptions: [SensorOption]?
    private(set) var displayInventory: DisplayInventory?
    private(set) var topologyInventory: USBTopology?
    private(set) var sampleInterval = SamplingInterval.validated(UserDefaults.standard.double(forKey: "sampleInterval")) ?? SamplingInterval.standard
    @ObservationIgnored var intervalChanged: (() -> Void)?
    @ObservationIgnored private var refreshing = false
    private(set) var copyLabel = "Copy JSON"
    private(set) var trends: [String: Trend] = [:]
    private(set) var channels: [String: PowerChannel] = [:]
    private(set) var resistance = ChargingPath()
    private(set) var cables = CableHistory() {
        didSet {
            let inventory = CableInventory(cables)
            if inventory != cableInventory { cableInventory = inventory }
        }
    }
    private(set) var cableInventory = CableInventory(CableHistory())
    private(set) var archiveIssue: String?
    var page: InspectorPage = .overview {
        didSet {
            if page != oldValue && (page == .processes || oldValue == .processes) {
                refresh(inventory: false)
            }
        }
    }
    var appActive = false
    var settingsPane: SettingsPane = .general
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
    @ObservationIgnored private(set) var metrics: [Metric] = []
    private(set) var metricOptions: [Metric] = []
    private(set) var metricValues: [String: MetricValue] = [:]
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
                cableInventory = CableInventory(cables)
            } catch {
                archiveIssue = "Could not read the cable library. The original file is preserved."
            }
        }
    }

    func setSampleInterval(_ interval: TimeInterval) {
        guard let value = SamplingInterval.validated(interval), value != sampleInterval else { return }
        // Close the old observation window with its original cadence. An
        // already running capture has its own copy of the previous interval.
        refresh(inventory: false)
        sampleInterval = value
        UserDefaults.standard.set(value, forKey: "sampleInterval")
        intervalChanged?()
    }

    func refresh(inventory: Bool = true) {
        guard !paused else { return }
        guard !refreshing else {
            if inventory { pendingInventory = true }
            return
        }
        refreshing = true
        let interval = sampleInterval
        let expected = generation
        let includeProcesses = wantsProcesses
        let source = sampler
        let pins = windowPins + panelPins + statusPins + Array(PetPreferences.shared.activePins)
        let sensorKeys: Set<String>? = inspectorVisible || flight.needsTemperatures ? nil : Set(pins.compactMap {
            $0 == "system.consumption.watts" ? "PSTR" : $0.hasPrefix("smc.") ? String($0.dropFirst(4)) : nil
        })
        Task {
            let reading = await source.capture(inventory: inventory, includeProcesses: includeProcesses,
                                               sensorKeys: sensorKeys, expectedInterval: interval)
            if !paused && generation == expected { observe(reading, expectedInterval: interval) }
            refreshing = false
            if pendingInventory || wantsProcesses != includeProcesses {
                let scan = pendingInventory
                pendingInventory = false
                refresh(inventory: scan)
            }
        }
    }

    private func observe(_ reading: Snapshot, expectedInterval: TimeInterval) {
        let time = reading.capturedAt
        if macOSVersion != reading.macOS { macOSVersion = reading.macOS }
        let ports = (reading.ports ?? []).map { PortOption(id: $0.id, kind: $0.kind) }
        if ports != portOptions { portOptions = ports }
        if displayInventory != reading.displays { displayInventory = reading.displays }
        let sensors = reading.sensors?.map(SensorOption.init)
        if sensors != sensorOptions { sensorOptions = sensors }
        if topologyInventory?.capturedAt != reading.topology?.capturedAt { topologyInventory = reading.topology }
        let prior = cables.current.mapValues(\.id)
        cables.observe(reading.ports ?? [], at: time, displays: reading.displays, expectedInterval: expectedInterval)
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
            trends[key, default: Trend()].append(values[key], at: time, expectedInterval: expectedInterval)
        }
        publishMetrics(reading.metrics)
        let selected = Set(windowPins + panelPins + statusPins)
        flight.observe(reading, pins: selected, expectedInterval: expectedInterval)
        usage.observe(reading)
        interfaceSharing.observe()
        let tracked = metrics.filter { !$0.id.hasPrefix("smc.") || selected.contains($0.id) }
        let active = Set(tracked.map(\.id))
        for key in Array(tracks.keys) where !active.contains(key) { tracks[key] = nil }
        for item in tracked { tracks[item.id, default: Trend()].append(item.value, at: time, expectedInterval: expectedInterval) }
        snapshot = reading
        updateStatus?()
    }

    private func publishMetrics(_ latest: [Metric]) {
        if !latest.elementsEqual(metricOptions, by: { $0.unavailable == $1 }) {
            var cells: [String: MetricValue] = [:]
            for item in latest {
                if let cell = metricValues[item.id], cell.unit == item.unit { cells[item.id] = cell }
                else { cells[item.id] = MetricValue(item) }
            }
            metricValues = cells
            metricOptions = latest.map(\.unavailable)
        }
        for item in latest {
            if let cell = metricValues[item.id], cell.value != item.value { cell.value = item.value }
        }
        metrics = latest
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
