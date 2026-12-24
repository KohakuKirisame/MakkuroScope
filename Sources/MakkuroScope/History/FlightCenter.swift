// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Observation
import UserNotifications
import ScopeCore
import Susuwatari
import Homura
import GriefSeed

/// Live diagnostics are bounded and independent of persistence or notification permission.
@MainActor @Observable
final class FlightCenter {
    private var engine = DiagnosticEngine()
    private var database: FlightRecorder?
    private var pending: Task<Void, Never>?
    private var changing: Task<Void, Never>?
    private var terminating = false
    private(set) var latestFrame: HistoryFrame?
    private(set) var sessions: [RecordingSession] = []
    private(set) var active: RecordingSession?
    private(set) var written = 0
    private(set) var busy = false
    private(set) var events: [DiagnosticEvent] = []
    private(set) var findings: [Diagnosis] = []
    private(set) var permissionPending = false
    var error: String?
    var alertError: String?
    var sessionName = ""
    var didStart: (() -> Void)?
    var rules: AlertRules {
        didSet {
            do { UserDefaults.standard.set(try JSONEncoder().encode(rules), forKey: "flight.rules") }
            catch { alertError = error.localizedDescription }
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: "flight.rules"),
           let value = try? JSONDecoder().decode(AlertRules.self, from: data) {
            rules = value
        } else {
            rules = AlertRules()
        }
    }

    var needsTemperatures: Bool {
        active != nil || (rules.notificationsEnabled && rules.temperatureAlertsEnabled)
    }

    func store() throws -> FlightRecorder {
        if let database { return database }
        let store = try FlightRecorder()
        database = store
        return store
    }

    func reload() async {
        do { sessions = try await store().sessions() }
        catch { self.error = error.localizedDescription }
    }

    func start() {
        guard active == nil, !busy, !terminating else { return }
        busy = true
        error = nil
        let date = Date()
        let input = sessionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = input.isEmpty ? date.formatted(date: .abbreviated, time: .standard) : input
        changing = Task {
            defer { busy = false }
            do {
                active = try await store().start(name: name, at: date)
                written = 0
                sessionName = ""
                engine.beginRecording()
                didStart?()
                await reload()
            } catch { self.error = error.localizedDescription }
        }
    }

    func stop() {
        guard active != nil, !busy else { return }
        busy = true
        changing = Task {
            await finish()
            busy = false
        }
    }

    private func finish() async {
        guard let session = active else { return }
        active = nil
        await pending?.value
        do {
            try await store().finish(sessionID: session.id, at: .now)
            await reload()
        } catch { self.error = error.localizedDescription }
    }

    func shutdown() async {
        terminating = true
        await changing?.value
        await finish()
        await pending?.value
        await database?.close()
    }

    func mark(_ session: UUID, text: String, time: Date) async {
        do {
            try await store().mark(sessionID: session, name: text, at: time)
            if session == active?.id {
                events.insert(.init(time: time, kind: "marker", title: text, detail: ""), at: 0)
                if events.count > 200 { events.removeLast(events.count - 200) }
            }
        } catch { self.error = error.localizedDescription }
    }

    func remove(_ session: UUID) async {
        guard active?.id != session, !busy else { return }
        do {
            try await store().delete(sessionID: session)
            await reload()
        } catch { self.error = error.localizedDescription }
    }

    func observe(_ snapshot: Snapshot, pins: Set<String>, expectedInterval: TimeInterval = SamplingInterval.standard) {
        guard !terminating else { return }
        let batch = engine.observe(snapshot, rules: rules, expectedInterval: expectedInterval)
        let current = HistoryFrame(snapshot: snapshot, pinned: pins.union(batch.events.compactMap(\.metricID)),
                                   expectedInterval: expectedInterval)
        latestFrame = current
        receive(batch, frame: active.map { snapshot.capturedAt >= $0.startedAt } == true ? current : nil)
    }

    func lifecycle(sleeping: Bool) {
        guard !terminating else { return }
        receive(engine.lifecycle(sleeping: sleeping, at: .now, rules: rules), frame: nil)
    }

    private func receive(_ batch: DiagnosticBatch, frame: HistoryFrame?) {
        if !batch.events.isEmpty { events = Array((batch.events.reversed() + events).prefix(200)) }
        if !batch.diagnoses.isEmpty { findings = Array((batch.diagnoses.reversed() + findings).prefix(100)) }
        if rules.notificationsEnabled {
            for item in batch.notifications { notify(item) }
        }
        guard let session = active, let database else { return }
        let newEvents = batch.events.filter { $0.time >= session.startedAt }
        let newFindings = batch.diagnoses.filter { $0.time >= session.startedAt }
        guard frame != nil || !newEvents.isEmpty || !newFindings.isEmpty else { return }
        // Keep writes ordered through sleep, a fast stop, and application termination.
        let prior = pending
        pending = Task { [weak self] in
            await prior?.value
            do {
                try await database.append(sessionID: session.id, frame: frame, events: newEvents, diagnoses: newFindings)
                if self?.active?.id == session.id, frame != nil { self?.written += 1 }
            } catch {
                if self?.active?.id == session.id { self?.active = nil }
                self?.error = "Recording stopped. " + error.localizedDescription
            }
        }
    }

    func enableAlerts(_ enabled: Bool) {
        guard !permissionPending else { return }
        alertError = nil
        if !enabled { rules.notificationsEnabled = false; return }
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            alertError = "Use the app bundle to enable macOS notifications."
            return
        }
        permissionPending = true
        Task {
            defer { permissionPending = false }
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                rules.notificationsEnabled = allowed
                if !allowed { alertError = "Allow MakkuroScope in System Settings → Notifications." }
            } catch { alertError = error.localizedDescription }
        }
    }

    private func notify(_ finding: Diagnosis) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = translated(finding.title)
        content.body = translated(finding.advice)
        content.sound = .default
        let request = UNNotificationRequest(identifier: finding.id.uuidString, content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { alertError = error.localizedDescription }
        }
    }
}

final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
