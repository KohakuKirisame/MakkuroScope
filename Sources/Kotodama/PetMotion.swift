// SPDX-License-Identifier: AGPL-3.0-only

import CoreGraphics
import Foundation

/// The first nine rows are shared by Codex and Petdex. Deliberately skip
/// transparent padding cells and the optional neutral pose after the idle loop.
public enum PetMotion: Int, CaseIterable, Sendable {
    case idle, right, left, wave, jump, failed, waiting, running, review

    public var milliseconds: [Int] {
        switch self {
        case .idle: [280, 110, 110, 140, 140, 320]
        case .right, .left: [120, 120, 120, 120, 120, 120, 120, 220]
        case .wave: [140, 140, 140, 280]
        case .jump: [140, 140, 140, 140, 280]
        case .failed: [140, 140, 140, 140, 140, 140, 140, 240]
        case .waiting: [150, 150, 150, 150, 150, 260]
        case .running: [120, 120, 120, 120, 120, 220]
        case .review: [150, 150, 150, 150, 150, 280]
        }
    }

    public init(mood: CompanionMood) {
        switch mood {
        case .scout, .charging: self = .idle
        case .inspect, .diagnostic: self = .review
        case .hot: self = .failed
        case .rest, .lowBattery: self = .waiting
        case .busy, .driveTest, .recording: self = .running
        }
    }

    /// Positive y points up in AppKit screen coordinates. Row nine starts at north.
    public static func gaze(dx: CGFloat, dy: CGFloat) -> Int {
        let direction = (Int((atan2(dx, dy) * 8 / .pi).rounded()) + 16) % 16
        return 9 * 8 + direction
    }
}

public extension PetPackage {
    func frame(_ index: Int) -> CGImage? {
        guard (0..<(hasDirections ? 88 : 72)).contains(index) else { return nil }
        return image.cropping(to: CGRect(x: index % 8 * 192, y: index / 8 * 208, width: 192, height: 208))
    }
}
