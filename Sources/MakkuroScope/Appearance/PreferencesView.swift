// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import Kotodama

enum SettingsPane { case general, appearance, pet }

struct PreferencesView: View {
    @Bindable var monitor: Monitor
    let compact: Bool
    @Bindable private var theme = Theme.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            Picker(tr("Settings"), selection: $monitor.settingsPane) {
                Text(tr("General")).tag(SettingsPane.general)
                Text(tr("Appearance")).tag(SettingsPane.appearance)
                Text(tr("Desktop pet")).tag(SettingsPane.pet)
            }
            .labelsHidden().pickerStyle(.segmented)
            .frame(maxWidth: 470)
            .padding(compact ? 12 : 14)
            .frame(maxWidth: .infinity)
            .background(Palette.canvas.opacity(0.90))
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch monitor.settingsPane {
                    case .general:
                        LanguageSelector().frame(maxWidth: 405).settingsSurface()
                        LoginItemSettings().settingsSurface()
                        SamplingSettings(monitor: monitor).settingsSurface()
                    case .appearance: appearanceSettings
                    case .pet: PetSettingsView(monitor: monitor, compact: compact)
                    }
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(compact ? 14 : 18)
                .frame(maxWidth: .infinity)
            }.id(monitor.settingsPane)
        }
    }

    @ViewBuilder private var appearanceSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Appearance")).font(.headline)
            AppearanceSelector(compact: compact)
        }.settingsSurface()
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Color scheme")).font(.headline)
            ColorSchemeSelector(compact: compact)
            Divider()
            Text(tr("Custom colors apply to the current light or dark appearance."))
                .font(.caption).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { colorControls.fixedSize() }
                VStack(alignment: .leading, spacing: 12) { colorControls }
            }
        }.settingsSurface()

        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Background image")).font(.headline)
            HStack(spacing: 12) {
                DashboardBackground()
                    .frame(width: compact ? 74 : 130, height: compact ? 54 : 80)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .overlay(AppearancePreviewBorder(selected: false))
                    .overlay {
                        if theme.importing { ProgressView().controlSize(.small) }
                        else if theme.wallpaper == nil { Image(systemName: "photo").font(.title2).foregroundStyle(.secondary) }
                    }
                VStack(alignment: .leading, spacing: 7) {
                    ViewThatFits(in: .horizontal) {
                        HStack { imageActions.fixedSize() }
                        VStack(alignment: .leading) { imageActions }
                    }
                    Text("JPEG · PNG · TIFF · HEIC · AVIF / AV1 · WebP")
                        .font(.caption).foregroundStyle(.secondary)
                    if !compact && theme.wallpaper != nil { opacityControl }
                }
            }
            if compact && theme.wallpaper != nil { opacityControl }
            if let error = theme.imageError { Text(tr(error)).font(.caption).foregroundStyle(.orange) }
        }.settingsSurface()
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, urls.count == 1, url.isFileURL, !theme.importing else { return false }
            theme.load(url: url, importing: true)
            return true
        }
    }

    private var opacityControl: some View {
        HStack(spacing: 10) {
            Text(tr("Image opacity")).font(.callout)
            Slider(value: $theme.opacity, in: 0...1, step: 0.01)
                .accessibilityLabel(tr("Image opacity"))
            Text(theme.opacity.formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit().frame(minWidth: 42, alignment: .trailing)
        }.frame(maxWidth: 410)
    }

    @ViewBuilder private var imageActions: some View {
        Button(tr("Choose image…")) { theme.chooseImage() }.disabled(theme.importing)
        if theme.wallpaper != nil || theme.imageError != nil {
            Button(tr("Remove image")) { theme.removeImage() }.disabled(theme.importing)
        }
    }

    @ViewBuilder private var colorControls: some View {
        ColorPicker(tr("Background color"), selection: swatch(\.background), supportsOpacity: false)
        ColorPicker(tr("Highlight color"), selection: swatch(\.highlight), supportsOpacity: false)
    }

    private func swatch(_ key: WritableKeyPath<ColorPair, UInt32>) -> Binding<Color> {
        let dark = scheme == .dark
        return Binding(get: { (dark ? theme.colors.dark : theme.colors.light)[keyPath: key].swatch },
                       set: { theme.update(key, to: $0, dark: dark) })
    }
}

extension View {
    @MainActor func settingsSurface() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
    }
}
