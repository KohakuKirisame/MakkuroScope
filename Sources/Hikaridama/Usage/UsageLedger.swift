// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

struct UsageDraft: Codable, Sendable {
    var summary: UsageSummary
    var lastSampleAt: Date?
}

struct UsageQueued: Codable, Sendable {
    let summary: UsageSummary
    var attempts = 0
    var nextAttemptAt: Date?
}

/// Consent, month boundaries and retry payloads are committed together before
/// a request starts. A submitted month can never acquire a second request ID.
struct UsageLedger: Codable, Sendable {
    var consentSince: Date?
    var draft: UsageDraft?
    var pending: [UsageQueued] = []
    var attemptedMonths: [String] = []
    var sentMonths: [String] = []
    var enabled: Bool { consentSince != nil }

    var valid: Bool {
        (draft?.summary.valid ?? true) && pending.allSatisfy {
            $0.summary.valid && (0...1_000_000).contains($0.attempts)
        } && attemptedMonths.allSatisfy(UsageMonth.valid) && sentMonths.allSatisfy(UsageMonth.valid)
            && Set(pending.map { $0.summary.month }).count == pending.count
            && !pending.contains(where: { $0.summary.month == draft?.summary.month })
            && (!enabled ? draft == nil && pending.isEmpty : true)
    }

    mutating func setEnabled(_ enabled: Bool, at date: Date) {
        if enabled {
            if consentSince == nil { consentSince = date }
        } else {
            consentSince = nil
            draft = nil
            pending.removeAll()
        }
        prune(at: date)
    }

    @discardableResult
    mutating func observe(_ observation: UsageObservation, dimensions: UsageDimensions, now: Date) -> Bool {
        guard let consentSince, observation.capturedAt >= consentSince, observation.capturedAt <= now,
              UsageMonth.identifier(at: observation.capturedAt) == UsageMonth.identifier(at: now) else { return false }
        let changedMonth = prepareMonth(at: observation.capturedAt, dimensions: dimensions)
        guard var current = draft, current.summary.month == UsageMonth.identifier(at: observation.capturedAt) else { return changedMonth }
        if let last = current.lastSampleAt, observation.capturedAt.timeIntervalSince(last) < 60 { return changedMonth }
        current.lastSampleAt = observation.capturedAt
        current.summary.bins.record(observation.charging, for: .charging)
        observation.links.forEach { current.summary.bins.record($0, for: .link) }
        current.summary.bins.record(observation.adapter, for: .adapter)
        observation.contracts.forEach { current.summary.bins.record($0, for: .contract) }
        draft = current
        return true
    }

    @discardableResult
    mutating func observeTest(at date: Date, readMBps: Double, writeMBps: Double,
                              dimensions: UsageDimensions, now: Date) -> Bool {
        guard let consentSince, date >= consentSince, date <= now,
              UsageMonth.identifier(at: date) == UsageMonth.identifier(at: now) else { return false }
        let changedMonth = prepareMonth(at: date, dimensions: dimensions)
        guard var current = draft, current.summary.month == UsageMonth.identifier(at: date) else { return changedMonth }
        current.summary.bins.record(readMBps, for: .throughput)
        current.summary.bins.record(writeMBps, for: .throughput)
        draft = current
        return true
    }

    @discardableResult
    private mutating func prepareMonth(at date: Date, dimensions: UsageDimensions) -> Bool {
        var changed = prune(at: date)
        let month = UsageMonth.identifier(at: date)
        if let current = draft, current.summary.month < month {
            pending.append(UsageQueued(summary: current.summary))
            draft = nil
            changed = true
        }
        // A backward clock change cannot reopen a month or move a draft back.
        if draft == nil, !attemptedMonths.contains(month), !pending.contains(where: { $0.summary.month == month }) {
            draft = UsageDraft(summary: UsageSummary(month: month, dimensions: dimensions))
            changed = true
        }
        return changed
    }

    mutating func freezeCurrent(preview: UsageSummary, at date: Date) throws {
        guard enabled, let current = draft?.summary, current.requestID == preview.requestID,
              preview.month == UsageMonth.identifier(at: date), current.month == preview.month,
              current.model == preview.model, current.osVersion == preview.osVersion,
              current.appVersion == preview.appVersion, preview.valid,
              UsageMetric.allCases.allSatisfy({ metric in zip(preview.bins[metric], current.bins[metric]).allSatisfy { $0 <= $1 } })
        else { throw UsageError.invalidState }
        // Freeze exactly the preview the user confirmed, even if another live
        // sample arrived while the preview was open.
        pending.append(UsageQueued(summary: preview))
        draft = nil
    }

    func next(at date: Date, force: Bool) -> UsageSummary? {
        guard enabled else { return nil }
        return pending.sorted { $0.summary.month < $1.summary.month }.first {
            $0.summary.month >= UsageMonth.earliest(at: date) && $0.summary.month <= UsageMonth.identifier(at: date)
                && (force || $0.nextAttemptAt == nil || $0.nextAttemptAt! <= date)
        }?.summary
    }

    mutating func beginAttempt(_ id: String, at date: Date) throws {
        guard enabled, let index = pending.firstIndex(where: { $0.summary.requestID == id }) else { throw UsageError.invalidState }
        pending[index].attempts = min(1_000_000, pending[index].attempts + 1)
        let delay = min(21_600, 900 * pow(2, Double(min(5, pending[index].attempts - 1))))
        pending[index].nextAttemptAt = date.addingTimeInterval(delay)
        let month = pending[index].summary.month
        if !attemptedMonths.contains(month) { attemptedMonths.append(month) }
    }

    mutating func accepted(_ id: String) {
        guard enabled, let item = pending.first(where: { $0.summary.requestID == id }) else { return }
        if !sentMonths.contains(item.summary.month) { sentMonths.append(item.summary.month) }
        pending.removeAll { $0.summary.requestID == id }
    }

    @discardableResult
    mutating func prune(at date: Date) -> Bool {
        let before = (pending.count, draft?.summary.month, attemptedMonths.count, sentMonths.count)
        let earliest = UsageMonth.earliest(at: date)
        pending.removeAll { $0.summary.month < earliest }
        if let draft, draft.summary.month < earliest { self.draft = nil }
        // These local month labels contain no identity or observations. They
        // remain after opt-out to prevent a second contribution upon re-enabling.
        attemptedMonths.removeAll { $0 < earliest }
        sentMonths.removeAll { $0 < earliest }
        return before != (pending.count, draft?.summary.month, attemptedMonths.count, sentMonths.count)
    }
}

@MainActor
protocol UsageStorage {
    func load() throws -> UsageLedger
    func save(_ value: UsageLedger) throws
}

struct UsageFileStorage: UsageStorage {
    let url: URL

    init(url: URL? = nil) {
        self.url = url ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MakkuroScope/Usage/monthly-v1.json")
    }

    func load() throws -> UsageLedger {
        guard FileManager.default.fileExists(atPath: url.path) else { return UsageLedger() }
        let data = try Data(contentsOf: url)
        guard data.count <= 256 * 1_024 else { throw UsageError.invalidState }
        let value = try JSONDecoder().decode(UsageLedger.self, from: data)
        guard value.valid else { throw UsageError.invalidState }
        return value
    }

    func save(_ value: UsageLedger) throws {
        guard value.valid else { throw UsageError.invalidState }
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(value)
        guard data.count <= 256 * 1_024 else { throw UsageError.invalidState }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
