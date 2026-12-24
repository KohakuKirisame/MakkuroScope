// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import Kotodama
import Hikaridama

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

    @MainActor var tint: Color {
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

struct CompanionBadge: View {
    let mood: CompanionMood
    let small: Bool

    var body: some View {
        Image(systemName: mood.symbol).font(.system(size: small ? 10 : 20, weight: .bold))
            .foregroundStyle(mood.tint)
            .frame(width: small ? 18 : 34, height: small ? 18 : 34)
            .background(Palette.surface, in: Circle())
            .overlay(Circle().strokeBorder(mood.tint.opacity(0.4)))
    }
}

/// The sidebar, popover and line card share the selected atlas with the floating
/// pet. Hiding the floating window does not change the in-app character.
struct CompanionPortrait: View {
    let mood: CompanionMood
    let small: Bool
    private let preferences = PetPreferences.shared

    var body: some View {
        let size: CGFloat = small ? 44 : 152
        ZStack {
            Circle().fill(mood.tint.opacity(0.13))
            if let sprite = preferences.sprite {
                PetArtwork(sprite: sprite, mood: mood)
                    .frame(width: size * 192 / 208, height: size)
                    .allowsHitTesting(false)
            } else if case .unavailable = preferences.failure {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .overlay(alignment: .bottomTrailing) {
            CompanionBadge(mood: mood, small: small)
                .offset(x: small ? 3 : -1, y: small ? 1 : -2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(preferences.displayName + " · " + tr(mood.caption))
        .onAppear { preferences.loadIfNeeded() }
    }
}

struct AboutView: View {
    let mood: CompanionMood
    let lineID: String
    let again: () -> Void
    let close: () -> Void
    private enum CheckState {
        case idle, checking, current, available(String), failed
    }
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    @State private var state: CheckState = .idle
    @State private var checkID = 0

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
        .padding(18).frame(width: 322)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary))
        .shadow(color: .black.opacity(0.20), radius: 16, y: 6)
        .task(id: checkID) {
            guard checkID > 0, let version else { return }
            do {
                let latest = try await ReleaseCheck.check(current: version)
                try Task.checkCancellation()
                state = latest.map(CheckState.available) ?? .current
            } catch {
                if !Task.isCancelled { state = .failed }
            }
        }
    }

    private var content: some View {
        let lines = Presentation.shared.labels.catalog.lines
        return VStack(spacing: 14) {
            HStack {
                Text(tr("About MakkuroScope"))
                    .font(.headline).lineLimit(1).truncationMode(.tail)
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .help(tr("Close"))
                    .accessibilityLabel(tr("Close"))
                    .keyboardShortcut(.cancelAction)
            }
            CompanionPortrait(mood: mood, small: false)
            Label(PetPreferences.shared.displayName + " · " + tr(mood.caption), systemImage: mood.symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(mood.tint)
            Divider()
            Text(verbatim: lines[lineID] ?? "")
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("mascot-caption")
            Button(action: again) { Label(tr("Another line"), systemImage: "shuffle") }
                .controlSize(.large)
            Divider()
            VStack(spacing: 8) {
                HStack {
                    Text(tr("Version {0}", version ?? tr("Unavailable"))).monospacedDigit()
                        .foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer(minLength: 6)
                    if case .checking = state {
                        ProgressView().controlSize(.small)
                        Text(tr("Checking…"))
                    } else {
                        Button(tr("Check for Updates")) {
                            state = .checking
                            checkID += 1
                        }
                        .disabled(version == nil)
                        .help(tr("Check the latest release on GitHub"))
                    }
                }
                switch state {
                case .idle, .checking: EmptyView()
                case .current:
                    Label(tr("No newer release found."), systemImage: "checkmark.circle")
                        .foregroundStyle(.secondary)
                case .available(let latest):
                    Link(tr("Download version {0}", latest), destination: ReleaseCheck.releases)
                case .failed:
                    Text(tr("Update check failed. Try again later.")).foregroundStyle(.secondary)
                    Link(tr("View release on GitHub"), destination: ReleaseCheck.releases)
                }
            }
            .font(.callout)
        }
    }
}
