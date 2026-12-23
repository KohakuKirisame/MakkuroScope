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
    let summary = UsageSummary(month: "2026-12", dimensions: usageDimensions)
    let object = try #require(JSONSerialization.jsonObject(with: summary.encoded()) as? [String: Any])
    #expect(Set(object.keys) == ["schema", "month", "requestID", "model", "osVersion", "appVersion", "bins"])
    let bins = try #require(object["bins"] as? [String: Any])
    #expect(Set(bins.keys) == Set(UsageMetric.allCases.map(\.rawValue)))
    #expect(summary.requestID.count == 32)
    #expect(summary.valid)
    let empty = UsageSummary(month: "2026-12", dimensions: dimensions)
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

@Test func usageOfflineMonthRolloverKeepsExactRetryPayload() throws {
    let december = usageDate("2026-12-31T23:59:59Z")
    let january = usageDate("2027-01-01T00:00:00Z")
    var ledger = UsageLedger()
    ledger.setEnabled(true, at: december)
    ledger.observe(.init(at: december, charging: 15), dimensions: usageDimensions, now: december)
    let original = try #require(ledger.draft?.summary)
    ledger.observe(.init(at: january, charging: 30), dimensions: usageDimensions, now: january)
    #expect(ledger.pending.count == 1)
    #expect(ledger.pending[0].summary == original)
    #expect(ledger.draft?.summary.month == "2027-01")
    #expect(ledger.draft?.summary.requestID != original.requestID)
    try ledger.beginAttempt(original.requestID, at: january)
    let restored = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(ledger))
    #expect(restored.valid)
    #expect(restored.next(at: january, force: false) == nil)
    let retry = try #require(restored.next(at: january.addingTimeInterval(901), force: false))
    #expect(try retry.encoded() == original.encoded())
}

@Test func usageManualSubmissionFreezesPreviewAndClosesMonth() throws {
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
    #expect(ledger.sentMonths == ["2026-12"])
    #expect(ledger.pending.isEmpty)
}

@Test func usageOptOutClearsQueueWithoutAllowingDuplicateMonth() throws {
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
    #expect(ledger.attemptedMonths == ["2026-12"])
    ledger.setEnabled(true, at: date)
    ledger.observe(.init(at: date), dimensions: usageDimensions, now: date)
    #expect(ledger.draft == nil)
    let january = usageDate("2027-01-01T00:00:00Z")
    ledger.observe(.init(at: january), dimensions: usageDimensions, now: january)
    #expect(ledger.draft?.summary.requestID != summary.requestID)
    #expect(ledger.draft?.summary.month == "2027-01")
}

@Test func usageClockChangesDoNotMixMonthsOrResurrectExpiredQueue() throws {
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
    #expect(ledger.draft?.summary.month == "2028-03")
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
    #expect(storage.value.attemptedMonths == ["2026-12"])
    model.setEnabled(false)
    #expect(model.previews.isEmpty && !model.sending)
    model.setEnabled(true)
    await probe.release()
    await Task.yield()
    model.observeTest(usageResult(at: date))
    #expect(model.previews.isEmpty)
    #expect(storage.value.sentMonths.isEmpty)
    model.shutdown()
}
