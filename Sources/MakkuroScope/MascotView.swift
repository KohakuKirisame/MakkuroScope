// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import Kotodama

extension CompanionMood {
    var symbol: String {
        switch self {
        case .scout: "sparkle"
        case .inspect: "magnifyingglass"
        case .rest: "moon.zzz.fill"
        case .charging: "bolt.fill"
        case .recording: "record.circle.fill"
        case .hot: "thermometer.high"
        case .driveTest: "externaldrive.fill"
        case .lowBattery: "battery.25percent"
        case .busy: "cpu"
        case .diagnostic: "stethoscope"
        }
    }

    var tint: Color {
        switch self {
        case .hot, .recording: .red
        case .charging: .green
        case .lowBattery, .busy: .orange
        case .rest: .indigo
        case .diagnostic: .purple
        default: Palette.accent
        }
    }
}

/// The same mascot poses and status badge appear in the sidebar and the menu bar panel.
struct CompanionPortrait: View {
    let mood: CompanionMood
    let small: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let artwork: [String: NSImage] = {
        var images: [String: NSImage] = [:]
        for name in Set(CompanionMood.allCases.map(\.illustration)) {
            if let url = Bundle.main.url(forResource: name, withExtension: "svg") {
                images[name] = NSImage(contentsOf: url)
            }
        }
        return images
    }()

    var body: some View {
        let scale: CGFloat = small ? 44 : 152
        ZStack {
            Circle().fill(mood.tint.opacity(0.13))
            if let image = Self.artwork[mood.illustration] {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(width: scale * 1.36)
                    .rotationEffect(.degrees(mood == .busy ? -9 : mood == .charging ? 5 : 0))
            }
        }
        .frame(width: scale, height: scale)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: mood.symbol).font(.system(size: small ? 10 : 20, weight: .bold))
                .foregroundStyle(mood.tint)
                .frame(width: small ? 18 : 34, height: small ? 18 : 34)
                .background(Palette.surface, in: Circle())
                .overlay(Circle().strokeBorder(mood.tint.opacity(0.4)))
                .offset(x: small ? 3 : -1, y: small ? 1 : -2)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: mood)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Makkuro · " + tr(mood.caption))
    }
}

struct MascotView: View {
    let mood: CompanionMood
    let lineID: String
    let again: () -> Void
    let close: () -> Void

    var body: some View {
        let lines = Presentation.shared.labels.catalog.lines
        let theme = lineID.split(separator: ".").dropFirst().first.map(String.init) ?? ""
        VStack(spacing: 14) {
            HStack {
                Text("Makkuro").font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .help(tr("Close"))
                    .accessibilityLabel(tr("Close"))
                    .keyboardShortcut(.cancelAction)
            }
            CompanionPortrait(mood: mood, small: false)
            Label(tr(mood.caption), systemImage: mood.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(mood.tint)
            Divider()
            VStack(spacing: 7) {
                Text(tr("A nod to {0}", tr(theme))).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(verbatim: lines[lineID] ?? "")
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("mascot-caption")
            }
            Button(action: again) { Label(tr("Another line"), systemImage: "shuffle") }
                .controlSize(.large)
        }
        .padding(18).frame(width: 322)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary))
        .shadow(color: .black.opacity(0.20), radius: 16, y: 6)
    }
}
