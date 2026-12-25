// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Kotodama
import ScopeCore
import SwiftUI

@MainActor @Observable
final class PetInteraction {
    var drag: PetMotion?
    var reaction: PetMotion?
    var gaze: Int?
}

struct PetView: View {
    let monitor: Monitor
    let interaction: PetInteraction
    private let preferences = PetPreferences.shared

    static func size(for pins: [String]) -> CGSize {
        CGSize(width: pins.isEmpty ? 146 : 190, height: 118 + (pins.isEmpty ? 0 : 14 + 19 * pins.count))
    }

    var body: some View {
        VStack(spacing: 0) {
            if let sprite = preferences.sprite {
                CompanionStatus(monitor: monitor) { mood in
                    PetArtwork(sprite: sprite, mood: mood, interaction: interaction)
                        .frame(width: 96, height: 104)
                        .overlay(alignment: .bottomTrailing) {
                            CompanionBadge(mood: mood, small: true).offset(x: 8)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(preferences.displayName + " · " + tr(mood.caption))
                }
                .frame(height: 110)
            }
            if !preferences.pins.isEmpty {
                VStack(spacing: 0) {
                    ForEach(preferences.pins, id: \.self) { id in
                        let metric = monitor.metricOptions.first { $0.id == id }
                        HStack(spacing: 6) {
                            Text(verbatim: label(id, metric)).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            LiveMetricText(monitor: monitor, id: id).fontWeight(.semibold)
                                .lineLimit(1).layoutPriority(1)
                        }
                        .frame(height: 19)
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(.system(size: 12, design: .rounded))
                .padding(.horizontal, 11).padding(.vertical, 7)
                .frame(width: 178)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
                .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
            }
        }
        .padding(.vertical, 4)
        .environment(\.locale, Presentation.shared.language.locale)
    }

    private func label(_ id: String, _ metric: Metric?) -> String {
        switch id {
        case "battery.charge.watts": tr("Charge")
        case "system.consumption.watts": tr("Consumption")
        default: translated(metric?.name ?? id)
        }
    }
}

/// Only the floating panel provides pointer gestures. The underlying action
/// always follows the same status, even when the desktop panel is disabled.
struct PetArtwork: View {
    let sprite: PetSprite
    let mood: CompanionMood
    var interaction: PetInteraction? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let reaction = interaction?.drag ?? interaction?.reaction
        PetSpriteView(sprite: sprite, motion: reaction ?? PetMotion(mood: mood),
                      gaze: reaction == nil && sprite.hasDirections && !reduceMotion ? interaction?.gaze : nil,
                      still: reduceMotion)
    }
}

/// Core Animation advances just the cropped cells for the active row. New
/// hardware samples do not restart the loop or cause a full atlas redraw.
struct PetSpriteView: NSViewRepresentable {
    let sprite: PetSprite
    let motion: PetMotion
    let gaze: Int?
    let still: Bool

    final class Sprite: NSView {
        weak var sprite: PetSprite?
        var index: Int?
        var playing = false
    }

    func makeNSView(context: Context) -> Sprite {
        let view = Sprite()
        view.layer = CALayer()
        view.wantsLayer = true
        view.layer?.contentsGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: Sprite, context: Context) {
        let first = gaze ?? motion.rawValue * 8
        let playing = !still && gaze == nil
        guard let layer = view.layer, sprite !== view.sprite || first != view.index || playing != view.playing else { return }
        view.sprite = sprite
        view.index = first
        view.playing = playing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.removeAnimation(forKey: "motion")
        let initial = sprite.frame(first)
        layer.contents = initial
        guard playing, let initial else { return }
        let durations = motion.milliseconds
        let total = Double(durations.reduce(0, +))
        let animation = CAKeyframeAnimation(keyPath: "contents")
        var frames = [initial]
        for offset in durations.indices.dropFirst() {
            guard let frame = sprite.frame(first + offset) else { return }
            frames.append(frame)
        }
        animation.values = frames
        animation.calculationMode = .discrete
        var elapsed = 0
        animation.keyTimes = durations.map { duration in
            defer { elapsed += duration }
            return NSNumber(value: Double(elapsed) / total)
        }
        animation.duration = total / 1000
        animation.repeatCount = .infinity
        layer.add(animation, forKey: "motion")
    }
}

struct PetBubble: View {
    let text: String
    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .multilineTextAlignment(.center)
            .frame(width: 214)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 13).padding(.vertical, 11)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.quaternary))
            .shadow(color: .black.opacity(0.16), radius: 4, y: 1).padding(6)
    }
}
