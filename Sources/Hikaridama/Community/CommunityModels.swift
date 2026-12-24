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

    func isValid(installations: Int, threshold: Int) -> Bool {
        guard basis == id.basis, valid >= 0, basis == .samples || valid <= installations,
              items.count <= 5_000, Set(items.map(\.label)).count == items.count else { return false }
        if items.isEmpty { return valid == 0 }
        var remaining = valid
        for item in items {
            guard !item.label.isEmpty, item.label.utf8.count <= 128,
                  item.count >= threshold, item.count <= remaining,
                  (0...100).contains(item.percent),
                  abs(item.percent - 100 * Double(item.count) / Double(valid)) <= 0.005_001 else { return false }
            remaining -= item.count
        }
        return suppressed == (remaining > 0)
    }
}

public protocol CommunityStatisticPeriod: Decodable, Identifiable, Sendable where ID == String {
    var installations: Int { get }
    var groups: [CommunityStatisticGroup] { get }
}

extension CommunityStatisticPeriod {
    public var orderedGroups: [CommunityStatisticGroup] {
        CommunityGroupID.allCases.compactMap { id in groups.first { $0.id == id } }
    }

    fileprivate func isValid(threshold: Int) -> Bool {
        installations >= threshold && groups.count == CommunityGroupID.allCases.count
            && Set(groups.map(\.id)).count == groups.count
            && groups.allSatisfy { $0.isValid(installations: installations, threshold: threshold) }
    }
}

public struct CommunityStatisticMonth: CommunityStatisticPeriod {
    public let month: String
    public let installations: Int
    public let groups: [CommunityStatisticGroup]
    public var id: String { month }

    fileprivate var validMonth: Bool {
        month.range(of: "^[0-9]{4}-(0[1-9]|1[0-2])$", options: .regularExpression).map {
            $0.lowerBound == month.startIndex && $0.upperBound == month.endIndex
        } == true
    }
}

public struct CommunityStatisticWeek: CommunityStatisticPeriod {
    public let week: String
    public let installations: Int
    public let groups: [CommunityStatisticGroup]
    public var id: String { week }

    fileprivate var validWeek: Bool {
        guard let date = UsageDay.date(week) else { return false }
        return UsageDay.calendar.component(.weekday, from: date) == 2
    }
}

public struct CommunityStatistics: Decodable, Sendable {
    public let generatedAt: String?
    public let threshold: Int
    public let months: [CommunityStatisticMonth]
    public let weeks: [CommunityStatisticWeek]

    private enum CodingKeys: CodingKey { case generatedAt, threshold, months, weeks }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        generatedAt = try fields.decodeIfPresent(String.self, forKey: .generatedAt)
        threshold = try fields.decode(Int.self, forKey: .threshold)
        months = try fields.decode([CommunityStatisticMonth].self, forKey: .months)
        // Earlier publications had only monthly statistics.
        weeks = try fields.decodeIfPresent([CommunityStatisticWeek].self, forKey: .weeks) ?? []
    }

    public var generatedDate: Date? {
        guard let generatedAt else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = generatedAt.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return formatter.date(from: generatedAt)
    }

    static func decode(_ data: Data) throws -> Self {
        let result = try JSONDecoder().decode(Self.self, from: data)
        guard result.threshold == 1 || result.threshold == 5,
              result.months.count <= 1_200, result.weeks.count <= 5_300,
              Set(result.months.map(\.month)).count == result.months.count,
              Set(result.weeks.map(\.week)).count == result.weeks.count,
              result.generatedAt == nil || result.generatedDate != nil,
              result.months.allSatisfy({ $0.validMonth && $0.isValid(threshold: result.threshold) }),
              result.weeks.allSatisfy({ $0.validWeek && $0.isValid(threshold: result.threshold) })
        else { throw CommunityError.invalidResponse }
        return result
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
