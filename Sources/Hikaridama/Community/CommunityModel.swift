// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation

/// This public-data browser has no machine context, consent state or monitoring
/// dependencies. A user action is the sole entry point for its GET requests.
@MainActor @Observable
public final class CommunityModel {
    public private(set) var statistics: CommunityStatistics?
    public private(set) var catalog: CommunityCatalog?
    public private(set) var statisticsIssue: String?
    public private(set) var catalogIssue: String?
    public private(set) var loading = false
    public private(set) var loadedAt: Date?
    public let endpoint: URL?
    @ObservationIgnored private let request: @Sendable (String) async throws -> Data
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    public convenience init() {
        let client = CommunityClient()
        self.init(endpoint: client.endpoint, request: { path in
            try await client.request("GET", path: path)
        })
    }

    init(endpoint: URL?, request: @escaping @Sendable (String) async throws -> Data) {
        self.endpoint = endpoint; self.request = request
    }

    public func load() {
        guard endpoint != nil, !loading else { return }
        loading = true
        statisticsIssue = nil; catalogIssue = nil
        let expected = generation
        task = Task { [weak self, request] in
            async let statistics = Self.fetchStatistics(request: request)
            async let catalog = Self.fetchCatalog(request: request)
            let results = await (statistics, catalog)
            guard let self, self.generation == expected, !Task.isCancelled else { return }
            self.loading = false
            self.task = nil
            switch results.0 {
            case .success(let value): self.statistics = value
            case .failure(let error): self.statisticsIssue = "Statistics could not be loaded: " + error.localizedDescription
            }
            switch results.1 {
            case .success(let value): self.catalog = value
            case .failure(let error): self.catalogIssue = "Compatibility reports could not be loaded: " + error.localizedDescription
            }
            if case .success = results.0, case .success = results.1 { self.loadedAt = .now }
        }
    }

    public func cancel() {
        generation += 1
        task?.cancel(); task = nil; loading = false
    }

    nonisolated private static func fetchStatistics(request: @Sendable (String) async throws -> Data) async -> Result<CommunityStatistics, Error> {
        do { return .success(try CommunityStatistics.decode(await request("/v1/statistics"))) }
        catch { return .failure(error) }
    }

    nonisolated private static func fetchCatalog(request: @Sendable (String) async throws -> Data) async -> Result<CommunityCatalog, Error> {
        do { return .success(try CommunityCatalog.decode(await request("/v1/community"))) }
        catch { return .failure(error) }
    }
}
