// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Hikaridama

@Test func communityMatchesBothRollingWindowsRegardlessOfResponseOrder() throws {
    let stats = try CommunityStatistics.decode(communityStatisticsFixture())
    #expect(stats.week.days == 7 && stats.month.days == 30)
    #expect(stats.week.from == "2026-12-28" && stats.month.from == "2026-12-05")
    #expect(stats.week.through == "2027-01-03" && stats.month.through == "2027-01-03")
    #expect(stats.week.installations == 1 && stats.month.installations == 3)
    #expect(stats.week.orderedGroups.map(\.id) == CommunityGroupID.allCases)
    let model = try #require(stats.week.groups.first { $0.id == .model })
    #expect(model.basis == .installations && model.valid == 1)
    #expect(model.items.first?.count == 1 && model.items.first?.percent == 100)
    let charging = try #require(stats.week.groups.first { $0.id == .charging })
    #expect(charging.basis == .samples && charging.valid == 3)
    #expect(charging.items.first?.count == 2 && charging.items.first?.percent == 66.67)
    #expect(stats.week.groups.first { $0.id == .link }?.valid == 0)
}

@Test func communityAllowsAnEmptyWindowWithoutHidingTheOtherWindow() throws {
    let stats = try CommunityStatistics.decode(communityStatisticsFixture(weekCount: 0))
    #expect(stats.week.installations == 0 && stats.week.groups.isEmpty)
    #expect(stats.month.installations == 3)
    let empty = try CommunityStatistics.decode(communityStatisticsFixture(weekCount: 0, monthCount: 0))
    #expect(empty.week.groups.isEmpty && empty.month.groups.isEmpty)
}

@Test func communityRejectsCalendarPeriodsAndInconsistentRanges() throws {
    for data in try [
        communityStatisticsFixture(weekStart: "2026-12-29"),
        communityStatisticsFixture(weekStart: "2026-12-32"),
        communityStatisticsFixture(through: "2027-01-02"),
        communityStatisticsFixture(weekDays: 30),
        communityStatisticsFixture(weekDays: 14),
        communityStatisticsFixture(weekCount: 4, monthCount: 3),
        communityStatisticsFixture(weekCount: -1),
        communityStatisticsFixture(threshold: 5)
    ] {
        #expect(throws: CommunityError.self) { try CommunityStatistics.decode(data) }
    }
}

@Test func communityRejectsIncorrectTotalsDuplicateDimensionsAndInconsistentShares() throws {
    for data in try [
        communityStatisticsFixture(chargingBasis: "installations"),
        communityStatisticsFixture(chargingPercent: 100),
        communityStatisticsFixture(duplicate: true),
        communityStatisticsFixture(chargingCount: 0),
        communityStatisticsFixture(chargingCount: 3),
        communityStatisticsFixture(suppressed: true)
    ] {
        #expect(throws: CommunityError.self) { try CommunityStatistics.decode(data) }
    }
}

@Test func communityCompatibilityFiltersReviewedPublishedFields() throws {
    let catalog = try CommunityCatalog.decode(communityCatalogFixture())
    #expect(catalog.coverage.reports == 7 && catalog.coverage.models == 2)
    #expect(catalog.verification == "reviewed")
    #expect(catalog.filtered(query: "mac14 1234", category: .device, status: .compatible).count == 1)
    #expect(catalog.filtered(query: "usb", category: .port, status: .limited).count == 1)
    #expect(catalog.filtered(query: "usb", category: .device, status: nil).isEmpty)
    #expect(catalog.filtered(query: "15.2", category: nil, status: nil).count == 2)
    #expect(catalog.filtered(query: "", category: nil, status: .incompatible).isEmpty)
}

@Test func communityCatalogRejectsUnreviewedAndContradictoryCoverage() throws {
    #expect(throws: CommunityError.self) { try CommunityCatalog.decode(communityCatalogFixture(verification: "unreviewed")) }
    #expect(throws: CommunityError.self) { try CommunityCatalog.decode(communityCatalogFixture(reports: 1)) }
    let empty = try CommunityCatalog.decode(Data(#"{"coverage":{"reports":0,"models":0},"items":[],"verification":"reviewed"}"#.utf8))
    #expect(empty.items.isEmpty)
}

@Test @MainActor func communityNeverLoadsWithoutAnExplicitConfiguredRequest() async throws {
    let probe = CommunityRequestProbe()
    let configured = CommunityModel(endpoint: URL(string: "https://example.invalid"), request: { try await probe.read($0) })
    #expect(configured.statistics == nil && configured.catalog == nil && !configured.loading)
    #expect(await probe.paths.isEmpty)
    let unconfigured = CommunityModel(endpoint: nil, request: { _ in
        Issue.record("An unconfigured community browser must not issue a request")
        return Data()
    })
    unconfigured.load()
    #expect(!unconfigured.loading)
    configured.load()
    await probe.receivedBoth()
    #expect(await probe.paths.sorted() == ["/v1/community", "/v3/statistics"])
    for _ in 0..<100 where configured.loading { try await Task.sleep(for: .milliseconds(5)) }
    #expect(configured.statistics?.week.days == 7 && configured.statistics?.month.days == 30)
    #expect(configured.catalog != nil && configured.statisticsIssue == nil)
    configured.cancel()
    #expect(!configured.loading)
}

private func communityStatisticsFixture(weekStart: String = "2026-12-28", through: String = "2027-01-03",
                                        weekDays: Int = 7, weekCount: Int = 1, monthCount: Int = 3,
                                        threshold: Int = 1, chargingBasis: String = "samples", chargingPercent: Double = 66.67,
                                        duplicate: Bool = false, chargingCount: Int = 2, suppressed: Bool = false) throws -> Data {
    func window(days: Int, from: String, count: Int) -> [String: Any] {
        let groups: [[String: Any]] = CommunityGroupID.allCases.reversed().map { id in
            var items: [[String: Any]] = []
            if id == .model {
                items = [["label": "Mac14,2", "count": count, "percent": 100]]
            } else if id == .charging {
                items = [["label": "0–<5 W", "count": chargingCount, "percent": chargingPercent],
                         ["label": "5–<15 W", "count": 1, "percent": 33.33]]
            }
            return ["id": duplicate && id == .link ? "charging" : id.rawValue,
                    "basis": id == .charging ? chargingBasis : id.basis.rawValue,
                    "valid": id == .charging ? 3 : id == .model ? count : 0,
                    "suppressed": suppressed, "items": items]
        }
        return ["days": days, "from": from, "through": through,
                "installations": count, "groups": count > 0 ? groups : []]
    }
    return try JSONSerialization.data(withJSONObject: [
        "generatedAt": "2027-01-03T00:01:00.000Z", "threshold": threshold,
        "windows": [window(days: 30, from: "2026-12-05", count: monthCount),
                    window(days: weekDays, from: weekStart, count: weekCount)]
    ])
}

private func communityCatalogFixture(verification: String = "reviewed", reports: Int = 7) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "coverage": ["reports": reports, "models": 2], "verification": verification,
        "items": [
            ["model": "Mac14,2", "osVersion": "15.2", "status": "compatible", "category": "device", "label": "1234:5678", "reports": 5],
            ["model": "Mac15,3", "osVersion": "15.2", "status": "limited", "category": "port", "label": "USB4", "reports": 2]
        ]
    ])
}

private actor CommunityRequestProbe {
    var paths: [String] = []
    var waiting: CheckedContinuation<Void, Never>?

    func read(_ path: String) throws -> Data {
        paths.append(path)
        if paths.count == 2 { waiting?.resume(); waiting = nil }
        switch path {
        case "/v3/statistics": return try communityStatisticsFixture()
        case "/v1/community": return try communityCatalogFixture()
        default: throw CommunityError.badRequest
        }
    }

    func receivedBoth() async {
        if paths.count == 2 { return }
        await withCheckedContinuation { waiting = $0 }
    }
}
