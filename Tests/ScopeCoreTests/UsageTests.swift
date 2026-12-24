// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import Susuwatari
@testable import Hikaridama

private let usageDimensions = UsageDimensions(model: "Mac14,2", osVersion: "15.2.0", appVersion: "0.5.0")
private func usageDate(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

@Test func usageBucketsPreserveZeroAndExcludeUnavailable() {
    var bins = UsageBins()
    for metric in UsageMetric.allCases {
        bins.record(nil, for: metric)
        bins.record(-1, for: metric)
        bins.record(.nan, for: metric)
        bins.record(.infinity, for: metric)
        #expect(bins[metric] == Array(repeating: 0, count: 7))
        bins.record(0, for: metric)
        metric.boundaries.forEach { bins.record($0, for: metric) }
        #expect(bins[metric] == Array(repeating: 1, count: 7))
        #expect(metric.bucketLabels.count == 7)
    }
}

@Test func usageDimensionsRejectFreeTextAndIdentifiers() throws {
    let dimensions = UsageDimensions(model: "/Users/person/Mac14,2", osVersion: "15.2 build 24C101", appVersion: "0.5.0-beta")
    #expect(dimensions.model == nil)
    #expect(dimensions.osVersion == nil)
    #expect(dimensions.appVersion == nil)
    #expect(UsageDimensions(model: "Mac14,2\n", osVersion: "15.2\n", appVersion: "0.5").model == nil)
    let summary = UsageSummary(day: "2026-12-01", dimensions: usageDimensions,
                               weekID: UsageSummary.randomID(), monthID: UsageSummary.randomID())
    let object = try #require(JSONSerialization.jsonObject(with: summary.encoded()) as? [String: Any])
    #expect(Set(object.keys) == ["schema", "day", "requestID", "weekID", "monthID",
                                 "model", "osVersion", "appVersion", "bins"])
    let bins = try #require(object["bins"] as? [String: Any])
    #expect(Set(bins.keys) == Set(UsageMetric.allCases.map(\.rawValue)))
    #expect(summary.schema == 2)
    let ids = [summary.requestID, summary.weekID, summary.monthID]
    #expect(Set(ids).count == 3)
    #expect(ids.allSatisfy(UsageSummary.validID))
    #expect(summary.valid)
    let empty = UsageSummary(day: "2026-12-01", dimensions: dimensions,
                             weekID: UsageSummary.randomID(), monthID: UsageSummary.randomID())
    let omitted = try #require(JSONSerialization.jsonObject(with: empty.encoded()) as? [String: Any])
    #expect(omitted["model"] == nil && omitted["osVersion"] == nil && omitted["appVersion"] == nil)
}

@Test func usageRequiresConsentAndSamplesAtMostOncePerMinute() {
    let start = usageDate("2026-12-10T12:00:00Z")
    var ledger = UsageLedger()
    #expect(!ledger.enabled)
    let disabledObservation = ledger.observe(.init(at: start, charging: 0), dimensions: usageDimensions, now: start)
    #expect(!disabledObservation)
    #expect(ledger.draft == nil)
    ledger.setEnabled(true, at: start)
    let oldObservation = ledger.observe(.init(at: start.addingTimeInterval(-1), charging: 100), dimensions: usageDimensions, now: start)
    #expect(!oldObservation)
    let freshObservation = ledger.observe(.init(at: start, charging: 0, links: [10], adapter: 96, contracts: [60]), dimensions: usageDimensions, now: start)
    #expect(freshObservation)
    let tooSoon = ledger.observe(.init(at: start.addingTimeInterval(30), charging: 100), dimensions: usageDimensions, now: start.addingTimeInterval(30))
    #expect(!tooSoon)
    #expect(ledger.draft?.summary.bins.charging == [1, 0, 0, 0, 0, 0, 0])
    #expect(ledger.draft?.summary.bins.link == [0, 0, 0, 1, 0, 0, 0])
    #expect(ledger.draft?.summary.bins.adapter == [0, 0, 0, 0, 1, 0, 0])
    #expect(ledger.draft?.summary.bins.contract == [0, 0, 0, 0, 1, 0, 0])
    #expect(ledger.draft?.summary.bins.throughput == Array(repeating: 0, count: 7))
}

@Test func usageOfflineDayRolloverKeepsExactRetryPayload() throws {
    let december = usageDate("2026-12-31T23:59:59Z")
    let january = usageDate("2027-01-01T00:00:00Z")
    var ledger = UsageLedger()
    ledger.setEnabled(true, at: december)
    ledger.observe(.init(at: december, charging: 15), dimensions: usageDimensions, now: december)
    let original = try #require(ledger.draft?.summary)
    ledger.observe(.init(at: january, charging: 30), dimensions: usageDimensions, now: january)
    #expect(ledger.pending.count == 1)
    #expect(ledger.pending[0].summary == original)
    #expect(ledger.draft?.summary.day == "2027-01-01")
    #expect(ledger.draft?.summary.requestID != original.requestID)
    try ledger.beginAttempt(original.requestID, at: january)
    let restored = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(ledger))
    #expect(restored.valid)
    #expect(restored.next(at: january, force: false) == nil)
    let retry = try #require(restored.next(at: january.addingTimeInterval(901), force: false))
    #expect(try retry.encoded() == original.encoded())
}

@Test func usageManualSubmissionFreezesPreviewAndClosesDay() throws {
    let start = usageDate("2026-12-01T00:00:00Z")
    var ledger = UsageLedger()
    ledger.setEnabled(true, at: start)
    ledger.observe(.init(at: start, charging: 5), dimensions: usageDimensions, now: start)
    let preview = try #require(ledger.draft?.summary)
    let later = start.addingTimeInterval(60)
    ledger.observe(.init(at: later, charging: 30), dimensions: usageDimensions, now: later)
    try ledger.freezeCurrent(preview: preview, at: later)
    #expect(ledger.pending[0].summary == preview)
    #expect(ledger.draft == nil)
    try ledger.beginAttempt(preview.requestID, at: later)
    ledger.accepted(preview.requestID)
    ledger.observe(.init(at: later.addingTimeInterval(60), charging: 100), dimensions: usageDimensions, now: later.addingTimeInterval(60))
    #expect(ledger.draft == nil)
    #expect(ledger.lastSentDay == "2026-12-01")
    #expect(ledger.pending.isEmpty)
}

@Test func usageOptOutClearsQueueWithoutAllowingDuplicateDay() throws {
    let date = usageDate("2026-12-01T00:00:00Z")
    var ledger = UsageLedger()
    ledger.setEnabled(true, at: date)
    ledger.observe(.init(at: date), dimensions: usageDimensions, now: date)
    let summary = try #require(ledger.draft?.summary)
    try ledger.freezeCurrent(preview: summary, at: date)
    try ledger.beginAttempt(summary.requestID, at: date)
    ledger.setEnabled(false, at: date)
    #expect(ledger.draft == nil && ledger.pending.isEmpty)
    #expect(ledger.next(at: date, force: true) == nil)
    #expect(ledger.lastAttemptedDay == "2026-12-01")
    ledger.setEnabled(true, at: date)
    ledger.observe(.init(at: date), dimensions: usageDimensions, now: date)
    #expect(ledger.draft == nil)
    let erased = String(decoding: try JSONEncoder().encode(ledger), as: UTF8.self)
    for id in [summary.requestID, summary.weekID, summary.monthID] { #expect(!erased.contains(id)) }
    let nextDay = usageDate("2026-12-02T00:00:00Z")
    ledger.observe(.init(at: nextDay), dimensions: usageDimensions, now: nextDay)
    let fresh = try #require(ledger.draft?.summary)
    #expect(fresh.requestID != summary.requestID)
    #expect(fresh.weekID != summary.weekID)
    #expect(fresh.monthID != summary.monthID)
    #expect(fresh.day == "2026-12-02")
}

@Test func usageClockChangesDoNotMixDaysOrResurrectExpiredQueue() throws {
    let january = usageDate("2027-01-01T00:00:00Z")
    var ledger = UsageLedger()
    ledger.setEnabled(true, at: usageDate("2026-01-01T00:00:00Z"))
    ledger.observe(.init(at: january, charging: 30), dimensions: usageDimensions, now: january)
    let before = try #require(ledger.draft?.summary)
    let december = usageDate("2026-12-31T23:59:00Z")
    ledger.observe(.init(at: december, charging: 100), dimensions: usageDimensions, now: december)
    #expect(ledger.draft?.summary == before)
    ledger.observe(.init(at: usageDate("2028-03-01T00:00:00Z")), dimensions: usageDimensions, now: usageDate("2028-03-01T00:00:00Z"))
    #expect(ledger.pending.isEmpty)
    #expect(ledger.draft?.summary.day == "2028-03-01")
}

@Test @MainActor func usagePersistsConsentAndErasureInLocalStore() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("usage-tests-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = UsageFileStorage(url: directory.appendingPathComponent("summary.json"))
    #expect(try !store.load().enabled)
    let date = usageDate("2026-12-01T00:00:00Z")
    var ledger = UsageLedger()
    ledger.setEnabled(true, at: date)
    ledger.observe(.init(at: date, charging: 0), dimensions: usageDimensions, now: date)
    try store.save(ledger)
    #expect(try store.load().draft?.summary == ledger.draft?.summary)
    ledger.setEnabled(false, at: date)
    try store.save(ledger)
    let erased = try store.load()
    #expect(!erased.enabled && erased.draft == nil && erased.pending.isEmpty)
}

@MainActor private final class UsageMemoryStorage: UsageStorage {
    var value = UsageLedger()
    var hasLegacyData = false
    func clearLegacy() throws { hasLegacyData = false }
    func load() throws -> UsageLedger { value }
    func save(_ value: UsageLedger) throws { self.value = value }
}

@Test @MainActor func usageNewTestsOnlyAndUnconfiguredServiceStayLocal() async throws {
    let date = usageDate("2026-12-01T00:00:00Z")
    let storage = UsageMemoryStorage()
    let model = UsageModel(storage: storage, endpoint: nil, transport: { _ in
        Issue.record("An unconfigured service must never send")
    }, dimensions: { usageDimensions }, now: { date })
    model.observeTest(usageResult(at: date))
    #expect(model.previews.isEmpty)
    model.setEnabled(true)
    model.observeTest(usageResult(at: date.addingTimeInterval(-1)))
    #expect(model.previews.isEmpty)
    let fresh = usageResult(at: date)
    model.observeTest(fresh)
    model.observeTest(fresh)
    let summary = try #require(model.currentSummary)
    #expect(summary.bins.throughput.reduce(0, +) == 2)
    #expect(summary.bins.charging.reduce(0, +) == 0)
    let text = try summary.json()
    #expect(!text.contains("sensitive-volume") && !text.contains(fresh.id.uuidString))
    model.submitCurrent(preview: summary)
    #expect(model.currentSummary == summary)
    #expect(!model.sending)
    model.setEnabled(false)
    #expect(model.previews.isEmpty && !storage.value.enabled)
    model.shutdown()
}

private func usageResult(at date: Date) -> DriveTestResult {
    DriveTestResult(date: date, volumeName: "sensitive-volume", fileSystem: "APFS", connection: "USB",
                    bytes: 1_000_000_000, writeSeconds: 2, syncSeconds: 0.5, readSeconds: 1)
}

private actor UsageTransportProbe {
    var body: Data?
    var waitingForBody: CheckedContinuation<Data, Never>?
    var waitingForRelease: CheckedContinuation<Void, Never>?

    func send(_ body: Data) async {
        self.body = body
        await withCheckedContinuation { release in
            waitingForRelease = release
            waitingForBody?.resume(returning: body)
            waitingForBody = nil
        }
    }
    func firstRequest() async -> Data {
        if let body { return body }
        return await withCheckedContinuation { waitingForBody = $0 }
    }
    func release() { waitingForRelease?.resume(); waitingForRelease = nil }
}

@Test @MainActor func usageOptOutIgnoresLateAcceptanceAndRemembersAttempt() async throws {
    let date = usageDate("2026-12-01T00:00:00Z")
    let storage = UsageMemoryStorage()
    let probe = UsageTransportProbe()
    let model = UsageModel(storage: storage, endpoint: URL(string: "https://example.invalid"),
        transport: { await probe.send($0) }, dimensions: { usageDimensions }, now: { date })
    model.setEnabled(true)
    model.observeTest(usageResult(at: date))
    let preview = try #require(model.currentSummary)
    model.submitCurrent(preview: preview)
    let body = await probe.firstRequest()
    #expect(try body == preview.encoded())
    #expect(storage.value.lastAttemptedDay == "2026-12-01")
    model.setEnabled(false)
    #expect(model.previews.isEmpty && !model.sending)
    model.setEnabled(true)
    await probe.release()
    await Task.yield()
    model.observeTest(usageResult(at: date))
    #expect(model.previews.isEmpty)
    #expect(storage.value.lastSentDay == nil)
    model.shutdown()
}

@Test func usageValidatesCalendarAndIndependentIDs() throws {
    #expect(UsageDay.valid("2028-02-29"))
    for value in ["2026-02-29", "2026-1-01", "2026-00-01", "2026-02-31", "2026-09-11\n"] {
        #expect(!UsageDay.valid(value))
    }
    let id = String(repeating: "a", count: 32)
    let duplicate = UsageSummary(day: "2026-12-01", dimensions: usageDimensions, weekID: id, monthID: id)
    #expect(!duplicate.valid)
    let invalid = UsageSummary(day: "2026-12-01", dimensions: usageDimensions, weekID: id.uppercased(), monthID: id)
    #expect(!invalid.valid)
    #expect(throws: UsageError.invalidState) { try invalid.encoded() }
}

@Test func usageRotatesWeekAndMonthIndependentlyAcrossRestarts() throws {
    var ledger = UsageLedger()
    ledger.setEnabled(true, at: usageDate("2026-12-31T23:59:00Z"))
    var results: [UsageSummary] = []
    for day in ["2026-12-31", "2027-01-01", "2027-01-03", "2027-01-04", "2027-02-01"] {
        let now = usageDate(day + "T23:59:00Z")
        ledger.observe(.init(at: now, charging: 0), dimensions: usageDimensions, now: now)
        let summary = try #require(ledger.draft?.summary)
        results.append(summary)
        try ledger.freezeCurrent(preview: summary, at: now)
        try ledger.beginAttempt(summary.requestID, at: now)
        ledger.accepted(summary.requestID)
        ledger = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(ledger))
        #expect(ledger.valid && ledger.pending.isEmpty)
    }
    #expect(Set(results.map(\.requestID)).count == results.count)
    #expect(results[0].weekID == results[1].weekID)
    #expect(results[0].monthID != results[1].monthID)
    #expect(results[1].weekID == results[2].weekID)
    #expect(results[2].weekID != results[3].weekID)
    #expect(results[1].monthID == results[3].monthID)
    #expect(results[3].monthID != results[4].monthID)
    #expect(results[3].weekID != results[4].weekID)
    ledger.advance(at: usageDate("2027-03-01T00:00:00Z"))
    let saved = String(decoding: try JSONEncoder().encode(ledger), as: UTF8.self)
    for result in results {
        #expect(!saved.contains(result.weekID) && !saved.contains(result.monthID))
    }
}

@Test func usageRetainsOnly35PastUTCDaysAndCurrentDraft() throws {
    let first = usageDate("2026-12-01T23:59:00Z")
    var ledger = UsageLedger()
    ledger.setEnabled(true, at: first)
    for index in 0...36 {
        let date = first.addingTimeInterval(Double(index) * 86_400)
        ledger.observe(.init(at: date, charging: Double(index)), dimensions: usageDimensions, now: date)
        #expect(ledger.valid)
        #expect(ledger.pending.count == min(index, 35))
    }
    let current = try #require(ledger.draft?.summary)
    #expect(current.day == "2027-01-06")
    #expect(ledger.pending.first?.summary.day == "2026-12-02")
    let now = usageDate("2027-01-06T23:59:30Z")
    try ledger.freezeCurrent(preview: current, at: now)
    #expect(ledger.valid && ledger.pending.count == 36)
    #expect(ledger.next(at: now, force: true, requestID: current.requestID) == current)
    ledger.advance(at: usageDate("2027-01-07T00:00:00Z"))
    #expect(ledger.pending.count == 35)
    #expect(ledger.pending.first?.summary.day == "2026-12-03")
    #expect(ledger.pending.last?.summary == current)
}

@Test @MainActor func usageSetupHoldsPreviousDayUntilConsentIsConfirmed() throws {
    let yesterday = usageDate("2026-12-03T23:59:00Z")
    let today = usageDate("2026-12-04T00:00:00Z")
    let storage = UsageMemoryStorage()
    storage.value.setEnabled(true, at: yesterday)
    storage.value.observe(.init(at: yesterday, charging: 22), dimensions: usageDimensions, now: yesterday)
    let model = UsageModel(storage: storage, endpoint: URL(string: "https://example.invalid"),
        transport: { _ in Issue.record("Setup must not send a queued summary") },
        dimensions: { usageDimensions }, now: { today }, sendOnLaunch: false)
    #expect(model.enabled && !model.sending && model.pendingCount == 1)
    #expect(storage.value.pending.first?.attempts == 0)
    model.setEnabled(false)
    #expect(!model.enabled && !model.sending && storage.value.pending.isEmpty)
    model.shutdown()
}

@Test @MainActor func usageLaunchSendsPreviousDayBeforeFirstObservation() async throws {
    let yesterday = usageDate("2026-12-03T23:59:00Z")
    let today = usageDate("2026-12-04T00:00:00Z")
    let storage = UsageMemoryStorage()
    storage.value.setEnabled(true, at: yesterday)
    storage.value.observe(.init(at: yesterday, charging: 22), dimensions: usageDimensions, now: yesterday)
    let prior = try #require(storage.value.draft?.summary)
    let probe = UsageTransportProbe()
    let model = UsageModel(storage: storage, endpoint: URL(string: "https://example.invalid"),
        transport: { await probe.send($0) }, dimensions: { usageDimensions }, now: { today })
    try #require(model.sending)
    let body = await probe.firstRequest()
    #expect(try body == prior.encoded())
    #expect(storage.value.pending.first?.attempts == 1)
    #expect(model.currentSummary == nil)
    model.observeTest(usageResult(at: today))
    #expect(model.currentSummary?.day == "2026-12-04")
    #expect(model.currentSummary?.bins.charging.reduce(0, +) == 0)
    #expect(model.currentSummary?.weekID == prior.weekID && model.currentSummary?.monthID == prior.monthID)
    await probe.release()
    for _ in 0..<100 where model.sending { try await Task.sleep(for: .milliseconds(10)) }
    #expect(!model.sending && model.pendingCount == 0)
    #expect(storage.value.lastSentDay == prior.day)
    model.shutdown()
}

@Test @MainActor func usageMonthlyConsentAndDraftStayOfflineUntilExplicitErasure() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("usage-legacy-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let legacy = directory.appendingPathComponent("monthly-v1.json")
    let data = Data(#"{"consentSince":1,"draft":{"schema":1,"month":"2026-11"}}"#.utf8)
    try data.write(to: legacy)
    let store = UsageFileStorage(url: directory.appendingPathComponent("daily-v2.json"))
    let now = usageDate("2026-12-01T00:00:00Z")
    let model = UsageModel(storage: store, endpoint: URL(string: "https://example.invalid"),
        transport: { _ in Issue.record("Legacy data must stay local") },
        dimensions: { usageDimensions }, now: { now })
    #expect(model.hasLegacyData && !model.enabled && model.storageIssue == nil)
    #expect(model.previews.isEmpty && !model.sending)
    #expect(try Data(contentsOf: legacy) == data)
    model.setEnabled(false)
    #expect(!model.hasLegacyData && !FileManager.default.fileExists(atPath: legacy.path))
    #expect(try !store.load().enabled)
    model.shutdown()
}
