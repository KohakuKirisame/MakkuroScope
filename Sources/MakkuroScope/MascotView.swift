// SPDX-License-Identifier: AGPL-3.0-only
import SwiftUI
import AppKit

/// A quiet, local companion for the header's Easter-egg popover.
/// Each pose is still, including when Reduce Motion is enabled.
struct MascotView: View {
    @State private var pose: MascotPose = .scout

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Makkuro").font(.headline)
                Spacer()
                Text(pose.codename)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            MascotIllustration(resource: pose.resource)
                .frame(height: 124)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(pose.accessibilityDescription)
            Text(pose.caption)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("mascot-caption")
            Picker("Makkuro's pose", selection: $pose) {
                ForEach(MascotPose.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .accessibilityLabel("Makkuro's pose")
        }
        .padding(16)
        .frame(width: 300, height: 230)
    }
}

private enum MascotPose: String, CaseIterable, Identifiable {
    case scout = "Scout"
    case inspect = "Inspect"
    case rest = "Rest"

    var id: String { rawValue }
    var resource: String {
        switch self {
        case .scout: "Mascot"
        case .inspect: "MascotInspect"
        case .rest: "MascotRest"
        }
    }
    var codename: String {
        switch self {
        case .scout: "SUSUWATARI"
        case .inspect: "CALCIFER"
        case .rest: "DANGO"
        }
    }
    var caption: String {
        switch self {
        case .scout: "Tiny fluff. Main-character curiosity."
        case .inspect: "Side quest: befriend the cable."
        case .rest: "Campfire break. Bring dango."
        }
    }
    var accessibilityDescription: String {
        switch self {
        case .scout: "Makkuro, a charcoal fluff with a mint USB-C visor, waves."
        case .inspect: "Makkuro leans forward to inspect a USB-C connector."
        case .rest: "Makkuro rests beside a curled USB-C cable."
        }
    }
}


private struct MascotIllustration: View {
    let resource: String

    var body: some View {
        if let url = Bundle.main.url(forResource: resource, withExtension: "svg"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable().scaledToFit()
        }
    }
}
