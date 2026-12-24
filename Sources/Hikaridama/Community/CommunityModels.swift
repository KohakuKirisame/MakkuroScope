// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public enum CommunityGroupID: String, Codable, CaseIterable, Identifiable, Sendable {
    case model, osVersion, appVersion, charging, link, throughput, adapter, contract
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .model: "Mac model"
        case .osVersion: "macOS version"
        case .appVersion: "MakkuroScope version"
        case .charging: "Battery charging · measured"
        case .link: "Negotiated link rate"
        case .throughput: "Storage throughput · tested"
        case .adapter: "Adapter rating · reported"
        case .contract: "Selected PD contract"
        }
    }
    public var basis: CommunityBasis {
        switch self {
        case .model, .osVersion, .appVersion: .installations
        default: .samples
        }
    }
}

public enum CommunityBasis: String, Codable, Sendable {
    case installations, samples
    public var label: String { self == .installations ? "valid installations" : "valid observation samples" }
}

public struct CommunityStatisticItem: Decodable, Identifiable, Sendable {
    public let label: String
    public let count: Int
    public let percent: Double
    public var id: String { label }
}

public struct CommunityStatisticGroup: Decodable, Identifiable, Sendable {
    public let id: CommunityGroupID
    public let basis: CommunityBasis
    public let valid: Int
    public let suppressed: Bool
    public let items: [CommunityStatisticItem]

    fileprivate func isValid(installations: Int) -> Bool {
        guard basis == id.basis, !suppressed, valid >= 0,
              basis == .samples || valid <= installations,
              items.count <= 5_000, Set(items.map(\.label)).count == items.count else { return false }
        var remaining = valid
        for item in items {
            guard !item.label.isEmpty, item.label.utf8.count <= 128,
                  item.count > 0, item.count <= remaining,
                  (0...100).contains(item.percent),
                  abs(item.percent - 100 * Double(item.count) / Double(valid)) <= 0.005_001 else { return false }
            remaining -= item.count
        }
        return remaining == 0
    }
}

public struct CommunityWindow: Decodable, Sendable {
    public let days: Int
    public let from: String
    public let through: String
    public let installations: Int
    public let groups: [CommunityStatisticGroup]

    public var orderedGroups: [CommunityStatisticGroup] {
        CommunityGroupID.allCases.compactMap { id in groups.first { $0.id == id } }
    }

    fileprivate func isValid(endingOn date: Date) -> Bool {
        guard through == UsageDay.identifier(at: date),
              let start = UsageDay.calendar.date(byAdding: .day, value: 1 - days, to: date),
              from == UsageDay.identifier(at: start) else { return false }
        if installations == 0 { return groups.isEmpty }
        return installations > 0 && groups.count == CommunityGroupID.allCases.count
            && Set(groups.map(\.id)).count == groups.count
            && groups.allSatisfy { $0.isValid(installations: installations) }
    }
}

public struct CommunityStatistics: Sendable {
    public let week: CommunityWindow
    public let month: CommunityWindow
    public let generatedDate: Date

    private struct Response: Decodable {
        let generatedAt: String
        let threshold: Int
        let windows: [CommunityWindow]
    }

    static func decode(_ data: Data) throws -> Self {
        let result = try JSONDecoder().decode(Response.self, from: data)
        let formatter = ISO8601DateFormatter()
        if result.generatedAt.contains(".") { formatter.formatOptions.insert(.withFractionalSeconds) }
        guard result.threshold == 1, result.windows.count == 2,
              let date = formatter.date(from: result.generatedAt),
              let week = result.windows.first(where: { $0.days == 7 }),
              let month = result.windows.first(where: { $0.days == 30 }),
              week.isValid(endingOn: date), month.isValid(endingOn: date),
              week.installations <= month.installations
        else { throw CommunityError.invalidResponse }
        return Self(week: week, month: month, generatedDate: date)
    }
}

public enum CommunityCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case device, cable, port
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .device: "Device"
        case .cable: "Cable"
        case .port: "Port"
        }
    }
}

public enum CommunityCompatibility: String, CaseIterable, Codable, Identifiable, Sendable {
    case compatible, limited, incompatible
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .compatible: "Compatible"
        case .limited: "Limited"
        case .incompatible: "Incompatible"
        }
    }
}

public struct CommunityCoverage: Decodable, Sendable {
    public let reports: Int
    public let models: Int
}

public struct CommunityCompatibilityItem: Decodable, Identifiable, Sendable {
    public let model: String?
    public let osVersion: String
    public let status: CommunityCompatibility
    public let category: CommunityCategory
    public let label: String
    public let reports: Int
    public var id: String {
        [model ?? "", osVersion, status.rawValue, category.rawValue, label].joined(separator: "\u{1f}")
    }
}

public struct CommunityCatalog: Decodable, Sendable {
    public let coverage: CommunityCoverage
    public let items: [CommunityCompatibilityItem]
    public let verification: String

    public func filtered(query: String, category: CommunityCategory?, status: CommunityCompatibility?) -> [CommunityCompatibilityItem] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return items.filter { item in
            (category == nil || item.category == category) && (status == nil || item.status == status)
                && words.allSatisfy { word in
                    [item.model ?? "", item.osVersion, item.label, item.category.title, item.status.title]
                        .contains { $0.localizedCaseInsensitiveContains(word) }
                }
        }
    }

    static func decode(_ data: Data) throws -> Self {
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.verification == "reviewed", result.coverage.reports >= 0,
              (0...result.coverage.reports).contains(result.coverage.models), result.items.count <= 1_000,
              Set(result.items.map(\.id)).count == result.items.count,
              result.items.allSatisfy({ item in
                  item.reports > 0 && item.reports <= result.coverage.reports && !item.label.isEmpty
                      && item.label.utf8.count <= 128 && item.osVersion.utf8.count <= 32
                      && (item.model?.utf8.count ?? 0) <= 64
              }) else { throw CommunityError.invalidResponse }
        return result
    }
}
