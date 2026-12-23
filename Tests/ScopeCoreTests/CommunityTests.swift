// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
@testable import Hikaridama

@Test func communityStatisticsKeepSuppressedDenominatorsAndEightGroups() throws {
    let statistics = try CommunityStatistics.decode(communityStatisticsFixture())
    #expect(statistics.generatedDate != nil)
    #expect(statistics.threshold == 5)
    let month = try #require(statistics.months.first)
    #expect(month.orderedGroups.map(\.id) == CommunityGroupID.allCases)
    let model = try #require(month.groups.first { $0.id == .model })
    #expect(model.suppressed)
    #expect(model.valid == 10)
    #expect(model.items.first?.count == 6)
    #expect(model.items.first?.percent == 60)
    #expect(model.basis == .installations)
    #expect(month.groups.first { $0.id == .charging }?.basis == .samples)
}

@Test func communityStatisticsSupportEmptyPublicationAndRejectWrongBasis() throws {
    let empty = try CommunityStatistics.decode(Data(#"{"generatedAt":null,"threshold":5,"months":[]}"#.utf8))
    #expect(empty.months.isEmpty && empty.generatedAt == nil)
    let wrong = try communityStatisticsFixture(chargingBasis: "installations")
    #expect(throws: CommunityError.self) { try CommunityStatistics.decode(wrong) }
    let unsafe = Data(#"{"generatedAt":null,"threshold":1,"months":[]}"#.utf8)
    #expect(throws: CommunityError.self) { try CommunityStatistics.decode(unsafe) }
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
    #expect(await probe.paths.sorted() == ["/v1/community", "/v1/statistics"])
    configured.cancel()
    #expect(!configured.loading)
}

private func communityStatisticsFixture(chargingBasis: String = "samples") throws -> Data {
    let groups: [[String: Any]] = CommunityGroupID.allCases.map { id in
        ["id": id.rawValue,
         "basis": id == .charging ? chargingBasis : id.basis.rawValue,
         "valid": id == .model ? 10 : 0,
         "suppressed": id == .model,
         "items": id == .model ? [["label": "Mac14,2", "count": 6, "percent": 60]] : []]
    }
    return try JSONSerialization.data(withJSONObject: [
        "generatedAt": "2026-12-01T10:00:00.000Z", "threshold": 5,
        "months": [["month": "2026-11", "installations": 10, "groups": groups]]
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
        case "/v1/statistics": return try communityStatisticsFixture()
        case "/v1/community": return try communityCatalogFixture()
        default: throw CommunityError.badRequest
        }
    }

    func receivedBoth() async {
        if paths.count == 2 { return }
        await withCheckedContinuation { waiting = $0 }
    }
}
