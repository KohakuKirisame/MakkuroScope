// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Kotodama

struct LanguageSelector: View {
    @Bindable private var presentation = Presentation.shared

    var body: some View {
        Picker(tr("Language"), selection: $presentation.languageOverride) {
            Text(tr("Follow System") + " · " + AppLanguage.system().name).tag(AppLanguage?.none)
            Divider()
            ForEach(AppLanguage.allCases, id: \.self) { language in
                Text(verbatim: language.name).tag(Optional(language))
            }
        }
    }
}

struct AppearanceSelector: View {
    var compact = false
    private let presentation = Presentation.shared

    var body: some View {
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
                        .overlay(AppearancePreviewBorder(selected: presentation.appearance == option))
                        Text(tr(option.title)).font(.callout).multilineTextAlignment(.center)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(presentation.appearance == option ? .isSelected : [])
            }
        }.frame(maxWidth: 448)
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

struct ColorSchemeSelector: View {
    let compact: Bool
    private let theme = Theme.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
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
                        .overlay(AppearancePreviewBorder(selected: option == theme.choice))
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
    }
}

struct AppearancePreviewBorder: View {
    let selected: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Palette.accent : .secondary.opacity(0.35),
                                                     lineWidth: selected ? 2.5 : 1)
    }
}
