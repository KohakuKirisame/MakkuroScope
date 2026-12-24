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

/// Only the active week and month need tokens. Frozen retries carry their own copies.
private struct UsageToken: Codable, Sendable {
    let start: Date
    let id: String

    init(start: Date) {
        self.start = start
        id = UsageSummary.randomID()
    }
}

/// Consent, day boundaries and retry payloads are committed together before a request starts.
struct UsageLedger: Codable, Sendable {
    private(set) var version = 2
    private(set) var consentSince: Date?
    private(set) var draft: UsageDraft?
    private(set) var pending: [UsageQueued] = []
    private(set) var lastAttemptedDay: String?
    private(set) var lastSentDay: String?
    private(set) var installationID: String?
    private(set) var initialDay: String?
    private(set) var confirmedAppVersion: String?
    private var week: UsageToken?
    private var month: UsageToken?
    var enabled: Bool { consentSince != nil }

    var valid: Bool {
        let summaries = pending.map(\.summary) + [draft?.summary].compactMap { $0 }
        let finals = summaries.filter { $0.initial != true }
        guard version == 2, summaries.count <= 37, summaries.allSatisfy(\.valid),
              Set(finals.map(\.day)).count == finals.count, summaries.count - finals.count <= 1,
              summaries.allSatisfy({ $0.installationID == nil || $0.installationID == installationID }),
              summaries.allSatisfy({ $0.initial != true || $0.day == initialDay }),
              installationID.map(UsageSummary.validID) ?? true,
              confirmedAppVersion == UsageDimensions.version(confirmedAppVersion),
              Set(summaries.map(\.requestID)).count == summaries.count,
              pending.allSatisfy({ (0...1_000_000).contains($0.attempts) }),
              [lastAttemptedDay, lastSentDay, initialDay].compactMap({ $0 }).allSatisfy(UsageDay.valid),
              [week, month].compactMap({ $0 }).allSatisfy({ UsageSummary.validID($0.id) })
        else { return false }
        if let summary = draft?.summary {
            guard summary.weekID == week?.id, summary.monthID == month?.id, summary.initial != true,
                  summary.day > (lastAttemptedDay ?? "") else { return false }
        }
        return enabled || (summaries.isEmpty && week == nil && month == nil && lastSentDay == nil
            && installationID == nil && initialDay == nil && confirmedAppVersion == nil)
    }

    mutating func setEnabled(_ enabled: Bool, at date: Date) {
        if enabled {
            if consentSince == nil { consentSince = date }
        } else {
            // Keep a date alone to avoid issuing a second request after re-enabling.
            consentSince = nil
            if let initialDay { lastAttemptedDay = max(lastAttemptedDay ?? "", initialDay) }
            installationID = nil
            initialDay = nil
            confirmedAppVersion = nil
            draft = nil
            pending.removeAll()
            week = nil
            month = nil
            lastSentDay = nil
        }
        advance(at: date)
    }

    /// Also runs at launch, even if a fresh live reading is not available yet.
    @discardableResult
    mutating func advance(at date: Date, appVersion: String? = nil) -> Bool {
        let earliest = UsageDay.earliest(at: date)
        let today = UsageDay.identifier(at: date)
        let count = pending.count
        pending.removeAll { $0.summary.day < earliest }
        var changed = count != pending.count
        if enabled && installationID == nil {
            let token = UsageSummary.randomID()
            installationID = token
            draft?.summary.attachInstallation(token)
            changed = true
        }
        if let current = draft, current.summary.day < today {
            if current.summary.day >= earliest { pending.append(UsageQueued(summary: current.summary)) }
            draft = nil
            changed = true
        }
        // The current day's open draft can outlive an app upgrade. Never change
        // completed days or the immutable bytes of an outstanding retry.
        if draft?.summary.day == today, let appVersion, draft?.summary.appVersion != appVersion {
            draft?.summary.appVersion = appVersion
            changed = true
        }
        if let week, week.start < periodStart(.weekOfYear, at: date) { self.week = nil; changed = true }
        if let month, month.start < periodStart(.month, at: date) { self.month = nil; changed = true }
        if let lastAttemptedDay, lastAttemptedDay < earliest { self.lastAttemptedDay = nil; changed = true }
        if let lastSentDay, lastSentDay < today { self.lastSentDay = nil; changed = true }
        if let initialDay, initialDay < earliest { self.initialDay = nil; changed = true }
        return changed
    }

    @discardableResult
    mutating func observe(_ observation: UsageObservation, dimensions: UsageDimensions, now: Date) -> Bool {
        let changed = advance(at: now, appVersion: dimensions.appVersion)
        guard var current = draftForObservation(at: observation.capturedAt, dimensions: dimensions, now: now)
        else { return changed }
        if let last = current.lastSampleAt, observation.capturedAt.timeIntervalSince(last) < 60 { return changed }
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
        let changed = advance(at: now, appVersion: dimensions.appVersion)
        guard var current = draftForObservation(at: date, dimensions: dimensions, now: now) else { return changed }
        current.summary.bins.record(readMBps, for: .throughput)
        current.summary.bins.record(writeMBps, for: .throughput)
        draft = current
        return true
    }

    private func periodStart(_ unit: Calendar.Component, at date: Date) -> Date {
        UsageDay.calendar.dateInterval(of: unit, for: date)!.start
    }

    private mutating func draftForObservation(at date: Date, dimensions: UsageDimensions, now: Date) -> UsageDraft? {
        guard let consentSince, date >= consentSince, date <= now, UsageDay.calendar.isDate(date, inSameDayAs: now)
        else { return nil }
        let day = UsageDay.identifier(at: date)
        if let draft { return draft.summary.day == day ? draft : nil }
        guard day > (lastAttemptedDay ?? ""), !pending.contains(where: { $0.summary.day >= day }) else { return nil }
        let weekStart = periodStart(.weekOfYear, at: date)
        let monthStart = periodStart(.month, at: date)
        if week == nil { week = UsageToken(start: weekStart) }
        if month == nil { month = UsageToken(start: monthStart) }
        guard let week, week.start == weekStart, let month, month.start == monthStart else { return nil }
        return UsageDraft(summary: UsageSummary(day: day, dimensions: dimensions, weekID: week.id,
                                                monthID: month.id, installationID: installationID))
    }

    /// Move the observations already collected into an immutable first request.
    /// Keep the sample clock and a fresh set of counters for the rest of the day.
    mutating func queueFirstSnapshot(at date: Date, dimensions: UsageDimensions) -> Bool {
        guard enabled, let installationID, var current = draft, pending.isEmpty,
              current.summary.day == UsageDay.identifier(at: date),
              current.summary.day != initialDay, current.summary.installationID == installationID else { return false }
        if let version = dimensions.appVersion { current.summary.appVersion = version }
        let snapshot = current.summary.firstSnapshot()
        pending.append(UsageQueued(summary: snapshot))
        initialDay = snapshot.day
        current.summary = UsageSummary(day: snapshot.day, dimensions: dimensions, weekID: snapshot.weekID,
                                       monthID: snapshot.monthID, installationID: installationID)
        draft = current
        return true
    }

    mutating func freezeCurrent(preview: UsageSummary, at date: Date) throws {
        guard enabled, let current = draft?.summary, current.requestID == preview.requestID,
              preview.day == UsageDay.identifier(at: date), current.day == preview.day,
              current.weekID == preview.weekID, current.monthID == preview.monthID,
              current.installationID == preview.installationID, current.initial == preview.initial,
              current.model == preview.model, current.osVersion == preview.osVersion,
              current.appVersion == preview.appVersion, preview.valid,
              UsageMetric.allCases.allSatisfy({ metric in zip(preview.bins[metric], current.bins[metric]).allSatisfy { $0 <= $1 } })
        else { throw UsageError.invalidState }
        // A live sample may have arrived while the preview was open.
        pending.append(UsageQueued(summary: preview))
        draft = nil
    }

    func next(at date: Date, force: Bool, requestID: String? = nil) -> UsageSummary? {
        guard enabled, !pending.isEmpty else { return nil }
        let range = UsageDay.earliest(at: date)...UsageDay.identifier(at: date)
        return pending.first {
            range.contains($0.summary.day) && (requestID == nil || requestID == $0.summary.requestID)
                && (force || ($0.nextAttemptAt ?? .distantPast) <= date)
        }?.summary
    }

    mutating func beginAttempt(_ id: String, at date: Date) throws {
        guard enabled, let index = pending.firstIndex(where: { $0.summary.requestID == id }) else { throw UsageError.invalidState }
        pending[index].attempts = min(1_000_000, pending[index].attempts + 1)
        let delay = min(21_600, 900 * pow(2, Double(min(5, pending[index].attempts - 1))))
        pending[index].nextAttemptAt = date.addingTimeInterval(delay)
        if pending[index].summary.initial != true {
            lastAttemptedDay = max(lastAttemptedDay ?? "", pending[index].summary.day)
        }
    }

    mutating func accepted(_ id: String, versionConfirmed: Bool = false) {
        guard enabled, let item = pending.first(where: { $0.summary.requestID == id }) else { return }
        if item.summary.initial != true { lastSentDay = max(lastSentDay ?? "", item.summary.day) }
        if versionConfirmed, let version = item.summary.appVersion, item.summary.installationID != nil {
            confirmVersion(version)
        }
        pending.removeAll { $0.summary.requestID == id }
    }

    mutating func confirmVersion(_ version: String) {
        guard enabled, installationID != nil else { return }
        confirmedAppVersion = version
    }
}

@MainActor
protocol UsageStorage {
    var hasLegacyData: Bool { get }
    func clearLegacy() throws
    func load() throws -> UsageLedger
    func save(_ value: UsageLedger) throws
}

struct UsageFileStorage: UsageStorage {
    let url: URL

    init(url: URL? = nil) {
        self.url = url ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MakkuroScope/Usage/daily-v2.json")
    }

    private var legacyURL: URL { url.deletingLastPathComponent().appendingPathComponent("monthly-v1.json") }

    var hasLegacyData: Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: legacyURL.path, isDirectory: &directory) && !directory.boolValue
    }

    // Never open the former monthly ledger or inherit its consent.
    func clearLegacy() throws {
        if hasLegacyData { try FileManager.default.removeItem(at: legacyURL) }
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
