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
    public let endpoint: URL?
    @ObservationIgnored private let storage: any UsageStorage
    @ObservationIgnored private let transport: @Sendable (Data) async throws -> Void
    @ObservationIgnored private let dimensions: @MainActor () -> UsageDimensions
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let launchedAt: Date
    @ObservationIgnored private var seenTests: Set<UUID> = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopped = false

    public convenience init() {
        let client = CommunityClient()
        self.init(storage: UsageFileStorage(), endpoint: client.endpoint, transport: { body in
            let data = try await client.request("POST", path: "/v1/usage", body: body)
            let response = try JSONDecoder().decode(UsageAcceptance.self, from: data)
            guard response.accepted else { throw UsageError.invalidResponse }
        }, dimensions: {
            let machine = MachineContext.current
            return UsageDimensions(model: machine.model, osVersion: machine.osVersion,
                                   appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        }, now: { .now })
    }

    init(storage: any UsageStorage, endpoint: URL?, transport: @escaping @Sendable (Data) async throws -> Void,
         dimensions: @escaping @MainActor () -> UsageDimensions, now: @escaping @MainActor () -> Date) {
        self.storage = storage; self.endpoint = endpoint; self.transport = transport
        self.dimensions = dimensions; self.now = now; launchedAt = now()
        do {
            ledger = try storage.load()
            let previous = ledger
            ledger.prune(at: now())
            if previous.pending.count != ledger.pending.count || previous.draft?.summary.month != ledger.draft?.summary.month {
                try storage.save(ledger)
            }
        } catch { storageIssue = "Usage statistics are paused: " + error.localizedDescription }
    }

    public var enabled: Bool { ledger.enabled }
    public var configured: Bool { endpoint != nil }
    public var currentMonth: String { UsageMonth.identifier(at: now()) }
    public var currentSummary: UsageSummary? {
        ledger.draft?.summary.month == currentMonth ? ledger.draft?.summary : nil
    }
    public var previews: [UsageSummary] {
        ((ledger.draft.map { [$0.summary] } ?? []) + ledger.pending.map(\.summary)).sorted { $0.month > $1.month }
    }
    public var pendingCount: Int { ledger.pending.count }
    public var currentMonthSent: Bool { ledger.sentMonths.contains(currentMonth) }
    public var currentMonthClosed: Bool {
        ledger.attemptedMonths.contains(currentMonth) || ledger.pending.contains { $0.summary.month == currentMonth }
    }
    public var canRetry: Bool { enabled && configured && !sending && storageIssue == nil && pendingCount > 0 }
    public var status: String {
        if !enabled { return "Off · no usage collection or sending" }
        if storageIssue != nil { return "Paused · local storage needs attention" }
        if sending { return "Sending a frozen monthly summary…" }
        if !configured { return "Local only · community service is not configured" }
        if currentMonthSent { return "This month was accepted · collection resumes next month" }
        if currentMonthClosed { return "This month is closed · its request cannot be replaced" }
        if pendingCount > 0 { return "\(pendingCount) monthly summary(s) waiting to send" }
        if currentSummary != nil { return "Collecting locally · sends after the UTC month ends" }
        return "Waiting for a new live observation"
    }

    public func setEnabled(_ enabled: Bool) {
        guard !stopped else { return }
        if !enabled {
            generation += 1
            task?.cancel(); task = nil; sending = false
            seenTests.removeAll()
            ledger.setEnabled(false, at: now())
            issue = nil
            // Erasure is persisted even when a prior operation failed. No
            // collection or request can proceed while an erasure error remains.
            do { try storage.save(ledger); storageIssue = nil }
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
        let date = now()
        var next = ledger
        if next.observe(UsageObservation(snapshot: snapshot), dimensions: dimensions(), now: date), !commit(next) { return }
        sendPending(force: false)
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
            if commit(next) { sendPending(force: true) }
        } catch { issue = "The preview is no longer current. Open the latest preview before sending." }
    }

    public func retryPending() { sendPending(force: true) }

    public func shutdown() {
        stopped = true
        generation += 1
        task?.cancel(); task = nil; sending = false
    }

    private func commit(_ value: UsageLedger) -> Bool {
        do { try storage.save(value); ledger = value; return true }
        catch {
            storageIssue = "Usage statistics are paused: " + error.localizedDescription
            return false
        }
    }

    private func sendPending(force: Bool) {
        guard enabled, configured, !stopped, storageIssue == nil, !sending,
              let summary = ledger.next(at: now(), force: force) else { return }
        do {
            let body = try summary.encoded()
            var next = ledger
            try next.beginAttempt(summary.requestID, at: now())
            guard commit(next) else { return }
            let expectedGeneration = generation
            sending = true
            issue = nil
            task = Task { [weak self, transport] in
                let result: Result<Void, Error>
                do { try await transport(body); result = .success(()) }
                catch { result = .failure(error) }
                guard let self, self.generation == expectedGeneration, self.enabled, !self.stopped else { return }
                self.sending = false
                self.task = nil
                switch result {
                case .success:
                    var accepted = self.ledger
                    accepted.accepted(summary.requestID)
                    if self.commit(accepted) { self.sendPending(force: false) }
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
