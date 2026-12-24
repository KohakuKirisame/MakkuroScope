// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import Kotodama

enum SettingsPane { case general, appearance, pet }

struct PreferencesView: View {
    @Bindable var monitor: Monitor
    let compact: Bool
    @Bindable private var presentation = Presentation.shared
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
                        languageSettings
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

    private var languageSettings: some View {
        Picker(tr("Language"), selection: $presentation.languageOverride) {
            Text(tr("Follow System") + " · " + AppLanguage.system().name).tag(AppLanguage?.none)
            Divider()
            ForEach(AppLanguage.allCases, id: \.self) { language in
                Text(verbatim: language.name).tag(Optional(language))
            }
        }
        .frame(maxWidth: 405)
        .settingsSurface()
    }

    @ViewBuilder private var appearanceSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Appearance")).font(.headline)
            HStack(alignment: .top, spacing: compact ? 9 : 18) {
                ForEach(AppAppearance.allCases, id: \.self) { option in
                    Button { presentation.appearance = option } label: {
                        VStack(spacing: 8) {
                            ZStack {
                                skin(dark: option == .dark)
                                if option == .system {
                                    skin(dark: true).mask(GeometryReader { proxy in
                                        Rectangle().frame(width: proxy.size.width * 0.5).offset(x: proxy.size.width * 0.5)
                                    })
                                }
                            }
                            .aspectRatio(1.7, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay(border(presentation.appearance == option))
                            Text(tr(option.title)).font(.callout).multilineTextAlignment(.center)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(presentation.appearance == option ? .isSelected : [])
                }
            }.frame(maxWidth: 448)
        }.settingsSurface()
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Color scheme")).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: compact ? 3 : 6), spacing: 12) {
                ForEach(AppColors.allCases, id: \.self) { option in
                    Button { theme.choice = option } label: {
                        VStack(spacing: 5) {
                            let colors = option.colors ?? theme.customColors
                            let pair = scheme == .dark ? colors.dark : colors.light
                            HStack(spacing: 0) {
                                pair.background.swatch
                                pair.highlight.swatch
                            }
                            .frame(height: 34)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(border(option == theme.choice))
                            .overlay {
                                if theme.choice == option {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.white, .black.opacity(0.65))
                                }
                            }
                            Text(tr(option.rawValue)).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(theme.choice == option ? .isSelected : [])
                }
            }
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
                    .overlay(border(false))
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

    private func border(_ selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Palette.accent : .secondary.opacity(0.35),
                                                     lineWidth: selected ? 2.5 : 1)
    }

    private func skin(dark: Bool) -> some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                VStack(spacing: 5) {
                    ForEach(0..<4, id: \.self) { index in
                        Capsule().fill(index == 1 ? Palette.accent : Color.secondary.opacity(0.28)).frame(height: 4)
                    }
                    Spacer()
                }.padding(7).frame(width: proxy.size.width * 0.32).background(Palette.sidebar)
                Image(systemName: dark ? "moon.stars.fill" : "sun.max.fill")
                    .font(.title2).foregroundStyle(dark ? Palette.accent : .orange)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.canvas)
            }.environment(\.colorScheme, dark ? .dark : .light)
        }
    }
}

private extension View {
    @MainActor func settingsSurface() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
    }
}
