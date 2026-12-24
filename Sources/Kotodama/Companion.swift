// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public enum CompanionMood: String, CaseIterable, Sendable {
    case scout, inspect, rest, charging, recording, hot, driveTest, lowBattery, busy, diagnostic

    public var caption: String {
        switch self {
        case .scout: "Exploring"
        case .inspect: "Inspecting"
        case .rest: "Resting"
        case .charging: "Charging"
        case .recording: "Recording"
        case .hot: "High thermal pressure"
        case .driveTest: "Testing a drive"
        case .lowBattery: "Low battery"
        case .busy: "Processing"
        case .diagnostic: "Diagnostics active"
        }
    }

    public var illustration: String {
        switch self {
        case .rest, .lowBattery, .hot: "MascotRest"
        case .inspect, .driveTest, .diagnostic, .busy: "MascotInspect"
        case .charging, .recording, .scout: "Mascot"
        }
    }

    /// The badge describes observed state only, never a diagnosis inferred from the quote.
    public static func resolve(thermal: String?, testing: Bool, recording: Bool,
                               charging: Bool?, battery: Int?, cpu: Double?, inspecting: Bool,
                               diagnostic: Bool, active: Bool, dark: Bool) -> Self {
        if thermal == "Critical" || thermal == "Serious" { return .hot }
        if testing { return .driveTest }
        if recording { return .recording }
        if let battery, battery <= 15, charging == false { return .lowBattery }
        if diagnostic { return .diagnostic }
        if let cpu, cpu >= 80 { return .busy }
        if inspecting { return .inspect }
        if charging == true { return .charging }
        if !active || (dark && (cpu.map { $0 < 10 } == true)) { return .rest }
        return .scout
    }
}

/// An app-session shuffle bag. Exhaust a deck before recycling it, including
/// when somebody switches languages or moves between the main window and panel.
public struct LineDeck {
    private var remaining: [String] = []
    private var previous: String?
    public init() {}

    public mutating func draw(from lines: [String: String]) -> String? {
        guard !lines.isEmpty else { return nil }
        if remaining.isEmpty {
            remaining = lines.keys.shuffled()
            if remaining.count > 1, remaining.last == previous { remaining.swapAt(0, remaining.count - 1) }
        }
        previous = remaining.popLast()
        return previous
    }
}
