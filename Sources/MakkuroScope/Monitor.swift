// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Observation
import Calcifer
import GriefSeed
import Homura
import ScopeCore

@Observable @MainActor
final class Monitor {
    private(set) var snapshot: Snapshot?
    private(set) var refreshing = false
    private(set) var copyLabel = "Copy JSON"
    private(set) var trends: [String: Trend] = [:]
    private(set) var channels: [String: PowerChannel] = [:]
    private(set) var resistance = ChargingPath()
    private(set) var cables = CableHistory()
    private(set) var archiveIssue: String?
    var page: InspectorPage = .overview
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
        let previous = inventory ? nil : snapshot
        let expected = generation
        Task {
            let reading = await Task.detached(priority: .utility) {
                Snapshot.capture(reusingInventoryFrom: previous)
            }.value
            if !paused && generation == expected { observe(reading) }
            refreshing = false
            if pendingInventory {
                pendingInventory = false
                refresh()
            }
        }
    }

    private func observe(_ reading: Snapshot) {
        let time = reading.capturedAt
        let prior = cables.current.mapValues(\.id)
        cables.observe(reading.ports ?? [], at: time)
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
        snapshot = reading
    }

    func resetTrends() {
        trends.removeAll()
        channels.removeAll()
        resistance = ChargingPath()
        refresh()
    }

    func pause() {
        generation += 1
        paused = true
        for key in Array(trends.keys) { trends[key]?.append(nil, at: .now) }
        resistance = ChargingPath()
        cables.stopObserving()
        saveProfiles()
    }

    func resume() {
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
