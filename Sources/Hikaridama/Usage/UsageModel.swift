// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation
import ScopeCore
import Susuwatari

@MainActor @Observable
public final class UsageModel {
    private var ledger = UsageLedger()
    public private(set) var sending = false
    public private(set) var issue: String?
    public private(set) var storageIssue: String?
    public private(set) var hasLegacyData = false
    public let endpoint: URL?
    @ObservationIgnored private let storage: any UsageStorage
    @ObservationIgnored private let transport: @Sendable (Int, Data) async throws -> Void
    @ObservationIgnored private let hasActivity: @Sendable (String) async throws -> Bool
    @ObservationIgnored private var checkedDay: String?
    @ObservationIgnored private var retryCheckAt = Date.distantPast
    private var checking = false
    @ObservationIgnored private let dimensions: @MainActor () -> UsageDimensions
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let launchedAt: Date
    @ObservationIgnored private var seenTests: Set<UUID> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopped = false

    public convenience init(sendOnLaunch: Bool = true) {
        let client = CommunityClient()
        self.init(storage: UsageFileStorage(), endpoint: client.endpoint, transport: { schema, body in
            let data = try await client.request("POST", path: schema == 3 ? "/v3/usage" : "/v2/usage", body: body)
            let response = try JSONDecoder().decode(UsageAcceptance.self, from: data)
            guard response.accepted else { throw UsageError.invalidResponse }
        }, hasActivity: { id in
            let body = try JSONEncoder().encode(["installationID": id])
            let data = try await client.request("POST", path: "/v3/usage/status", body: body)
            return try JSONDecoder().decode(UsageStatus.self, from: data).reported
        }, dimensions: {
            let machine = MachineContext.current
            return UsageDimensions(model: machine.model, osVersion: machine.osVersion,
                                   appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        }, now: { .now }, sendOnLaunch: sendOnLaunch)
    }

    init(storage: any UsageStorage, endpoint: URL?, transport: @escaping @Sendable (Int, Data) async throws -> Void,
         hasActivity: @escaping @Sendable (String) async throws -> Bool,
         dimensions: @escaping @MainActor () -> UsageDimensions, now: @escaping @MainActor () -> Date,
         sendOnLaunch: Bool = true) {
        self.storage = storage; self.endpoint = endpoint; self.transport = transport
        self.hasActivity = hasActivity
        self.dimensions = dimensions; self.now = now; launchedAt = now()
        hasLegacyData = storage.hasLegacyData
        do {
            ledger = try storage.load()
            if ledger.advance(at: launchedAt) { try storage.save(ledger) }
            // During setup, the first observation after consent resumes the queue.
            if sendOnLaunch { sendPending(force: false) }
        } catch { storageIssue = "Usage statistics are paused: " + error.localizedDescription }
    }

    public var enabled: Bool { ledger.enabled }
    public var configured: Bool { endpoint != nil }
    public var currentDay: String { UsageDay.identifier(at: now()) }
    public var currentSummary: UsageSummary? {
        ledger.draft?.summary.day == currentDay ? ledger.draft?.summary : nil
    }
    public var previews: [UsageSummary] {
        ((ledger.draft.map { [$0.summary] } ?? []) + ledger.pending.map(\.summary)).sorted { $0.day > $1.day }
    }
    public var pendingCount: Int { ledger.pending.count }
    public var currentDaySent: Bool { ledger.lastSentDay == currentDay }
    public var currentDayClosed: Bool {
        ledger.lastAttemptedDay == currentDay || ledger.pending.contains { $0.summary.day == currentDay && $0.summary.initial != true }
    }
    public var canRetry: Bool { enabled && configured && !sending && storageIssue == nil && pendingCount > 0 }
    public var status: String {
        if !enabled { return "Off · no usage collection or sending" }
        if storageIssue != nil { return "Paused · local storage needs attention" }
        if checking { return "Checking for a previous usage summary…" }
        if sending { return "Sending a daily summary…" }
        if !configured { return "Local only · community service is not configured" }
        if currentDaySent { return "Today’s summary was accepted · collection resumes at 00:00 UTC" }
        if currentDayClosed { return "Today’s summary is closed · collection resumes at 00:00 UTC" }
        if pendingCount > 0 { return "Daily summaries waiting to send · \(pendingCount)" }
        if ledger.initialDay == currentDay { return "First summary accepted · collecting new observations" }
        if currentSummary != nil { return "Collecting locally · sends after the UTC day ends" }
        return "Waiting for a new live observation"
    }

    public func setEnabled(_ enabled: Bool) {
        guard !stopped else { return }
        if !enabled {
            generation += 1
            task?.cancel(); task = nil; sending = false
            checking = false; checkedDay = nil; retryCheckAt = .distantPast
            seenTests.removeAll()
            ledger.setEnabled(false, at: now())
            issue = nil
            // Erasure is persisted even when a prior operation failed. No
            // collection or request can proceed while an erasure error remains.
            do {
                try storage.save(ledger)
                try storage.clearLegacy()
                hasLegacyData = false
                storageIssue = nil
            }
            catch { storageIssue = "Sending stopped. Could not clear local pending data: " + error.localizedDescription }
            return
        }
        guard storageIssue == nil else { return }
        var next = ledger
        next.setEnabled(true, at: now())
        if commit(next) { issue = nil }
    }

    public func observe(_ snapshot: Snapshot) {
        guard enabled, !stopped, storageIssue == nil else { return }
        observe(UsageObservation(snapshot: snapshot))
    }

    func observe(_ observation: UsageObservation) {
        guard enabled, !stopped, storageIssue == nil else { return }
        let date = now()
        var next = ledger
        if next.observe(observation, dimensions: dimensions(), now: date), !commit(next) { return }
        sendPending(force: false)
        checkFirstUpload(at: date)
    }

    // A check sends only the consent-scoped random ID. Never check during setup,
    // while a frozen retry is pending, or before the first eligible observation.
    private func checkFirstUpload(at date: Date) {
        guard enabled, configured, !stopped, storageIssue == nil, !sending, pendingCount == 0,
              date >= retryCheckAt, let draft = currentSummary, let id = draft.installationID,
              ledger.initialDay != draft.day, checkedDay != draft.day else { return }
        let expected = generation
        sending = true
        checking = true
        task = Task { [weak self, hasActivity] in
            let result: Result<Bool, Error>
            do {
                try Task.checkCancellation()
                result = .success(try await hasActivity(id))
            } catch { result = .failure(error) }
            guard let self, expected == self.generation, self.enabled, !self.stopped else { return }
            self.task = nil
            self.checking = false
            self.sending = false
            guard self.currentSummary?.requestID == draft.requestID, self.storageIssue == nil else { return }
            switch result {
            case .success(let reported):
                self.issue = nil
                self.checkedDay = draft.day
                if !reported {
                    var next = self.ledger
                    if next.queueFirstSnapshot(at: self.now(), dimensions: self.dimensions()), self.commit(next) {
                        self.sendPending(force: false)
                    }
                }
            case .failure(let error):
                self.retryCheckAt = self.now().addingTimeInterval(900)
                self.issue = error.localizedDescription
            }
        }
    }

    /// Call only from the successful completion of an explicitly confirmed
    /// external-drive test. This method never opens or enumerates test history.
    public func observeTest(_ result: DriveTestResult) {
        guard enabled, !stopped, storageIssue == nil, result.verified,
              result.date >= launchedAt, !seenTests.contains(result.id) else { return }
        let date = now()
        guard result.date <= date, let consent = ledger.consentSince, result.date >= consent else { return }
        var next = ledger
        if next.observeTest(at: result.date, readMBps: result.readMBps, writeMBps: result.writeMBps,
                            dimensions: dimensions(), now: date), commit(next) {
            seenTests.insert(result.id)
        }
        sendPending(force: false)
    }

    /// The caller presents this exact summary for confirmation first.
    public func submitCurrent(preview: UsageSummary) {
        guard enabled, configured, !stopped, storageIssue == nil, !sending else { return }
        do {
            var next = ledger
            try next.freezeCurrent(preview: preview, at: now())
            if commit(next) { sendPending(force: true, requestID: preview.requestID) }
        } catch { issue = "The preview is no longer current. Open the latest preview before sending." }
    }

    public func retryPending() { sendPending(force: true) }

    public func shutdown() {
        stopped = true
        generation += 1
        task?.cancel(); task = nil; sending = false
        checking = false
    }

    private func commit(_ value: UsageLedger) -> Bool {
        do { try storage.save(value); ledger = value; return true }
        catch {
            storageIssue = "Usage statistics are paused: " + error.localizedDescription
            return false
        }
    }

    private func sendPending(force: Bool, requestID: String? = nil) {
        let date = now()
        guard enabled, configured, !stopped, storageIssue == nil, !sending,
              let summary = ledger.next(at: date, force: force, requestID: requestID) else { return }
        do {
            let body = try summary.encoded()
            var next = ledger
            try next.beginAttempt(summary.requestID, at: date)
            guard commit(next) else { return }
            let expectedGeneration = generation
            sending = true
            issue = nil
            task = Task { [weak self, transport] in
                let result: Result<Void, Error>
                do {
                    try Task.checkCancellation()
                    try await transport(summary.schema, body)
                    result = .success(())
                }
                catch { result = .failure(error) }
                guard let self, self.generation == expectedGeneration, self.enabled, !self.stopped else { return }
                self.sending = false
                self.task = nil
                switch result {
                case .success:
                    var accepted = self.ledger
                    accepted.accepted(summary.requestID)
                    if self.commit(accepted) { self.sendPending(force: force && requestID == nil) }
                case .failure(let error):
                    if !(error is CancellationError) {
                        self.issue = "Not confirmed. The same summary will retry while statistics remain enabled. " + error.localizedDescription
                    }
                }
            }
        } catch { issue = error.localizedDescription }
    }
}

private struct UsageAcceptance: Decodable { let accepted: Bool }
private struct UsageStatus: Decodable { let reported: Bool }
