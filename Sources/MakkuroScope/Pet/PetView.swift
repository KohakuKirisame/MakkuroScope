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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func size(for pins: [String]) -> CGSize {
        CGSize(width: pins.isEmpty ? 146 : 190, height: 118 + (pins.isEmpty ? 0 : 14 + 19 * pins.count))
    }

    private var mood: CompanionMood {
        let sample = monitor.snapshot
        return .resolve(thermal: sample?.thermalState, testing: DriveTestModel.shared.running,
                        recording: monitor.flight.active != nil, charging: sample?.power?.isCharging,
                        battery: sample?.power?.batteryPercent,
                        cpu: sample?.silicon.groups.first { $0.id == "cpu" }?.utilizationPercent,
                        inspecting: monitor.inspectorVisible && [.explorer, .devices, .ports, .cables, .cards, .sensors, .displays].contains(monitor.page),
                        diagnostic: monitor.inspectorVisible && [.diagnostics, .share].contains(monitor.page),
                        active: monitor.appActive, dark: scheme == .dark)
    }

    var body: some View {
        let state = mood
        let motion = interaction.drag ?? interaction.reaction
        VStack(spacing: 0) {
            Group {
                if let sprite = preferences.sprite {
                    PetSpriteView(sprite: sprite, motion: motion ?? PetMotion(mood: state),
                                  gaze: motion == nil && sprite.hasDirections && !reduceMotion ? interaction.gaze : nil,
                                  still: reduceMotion)
                        .frame(width: 96, height: 104)
                        .accessibilityLabel(sprite.name + " · " + tr(state.caption))
                } else {
                    CompanionPortrait(mood: state, small: false)
                        .scaleEffect(0.61)
                        .frame(width: 132, height: 104)
                        .rotationEffect(.degrees(reduceMotion ? 0 : motion == .left ? -9 : motion == .right ? 9 : 0))
                        .offset(y: !reduceMotion && motion == .jump ? -6 : 0)
                        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: motion)
                        .phaseAnimator(reduceMotion ? [false] : [false, true]) { portrait, raised in
                            portrait.offset(y: raised ? -3 : 1)
                        } animation: { _ in .easeInOut(duration: 1.8) }
                }
            }
            .frame(height: 110)
            if !preferences.pins.isEmpty {
                VStack(spacing: 0) {
                    ForEach(preferences.pins, id: \.self) { id in
                        let metric = monitor.metrics.first { $0.id == id }
                        HStack(spacing: 6) {
                            Text(verbatim: label(id, metric)).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Text(verbatim: metric?.text ?? "—").monospacedDigit().fontWeight(.semibold)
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

/// Core Animation advances just the cropped cells for the active row. New
/// hardware samples do not restart the loop or cause a full atlas redraw.
struct PetSpriteView: NSViewRepresentable {
    let sprite: PetPackage
    let motion: PetMotion
    let gaze: Int?
    let still: Bool

    final class Sprite: NSView {
        var image: CGImage?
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
        guard let layer = view.layer, sprite.image !== view.image || first != view.index || playing != view.playing else { return }
        view.image = sprite.image
        view.index = first
        view.playing = playing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.removeAnimation(forKey: "motion")
        layer.contents = sprite.frame(first)
        guard playing else { return }
        let durations = motion.milliseconds
        let total = Double(durations.reduce(0, +))
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = durations.indices.compactMap { sprite.frame(first + $0) }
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
