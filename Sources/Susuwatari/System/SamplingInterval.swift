// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Regular app sampling. User actions, hotplug events and controlled experiments
/// have separate triggers and do not move the repeating deadline.
public enum SamplingInterval {
    public static let standard: TimeInterval = 2
    public static let range: ClosedRange<TimeInterval> = 0.5...60

    public static func validated(_ value: TimeInterval) -> TimeInterval? {
        guard value.isFinite, range.contains(value) else { return nil }
        return (value * 10).rounded() / 10
    }

    public static func parse(_ text: String, locale: Locale) -> TimeInterval? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = input.replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard normalized.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
              let seconds = TimeInterval(normalized) else { return nil }
        return validated(seconds)
    }

    public static func maximumGap(for expectedInterval: TimeInterval, minimum: TimeInterval = 6) -> TimeInterval {
        max(minimum, (validated(expectedInterval) ?? standard) * 1.5)
    }
}
