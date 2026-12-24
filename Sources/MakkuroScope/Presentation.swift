// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import Kotodama

@MainActor @Observable
final class Presentation {
    static let shared = Presentation()
    private(set) var labels: PresentationText
    var lineDeck = LineDeck()
    var preferencesChanged: (() -> Void)?

    var language: AppLanguage {
        didSet {
            guard language != oldValue else { return }
            labels = PresentationText(catalog: Catalog(language: language))
            UserDefaults.standard.set(language.rawValue, forKey: "interfaceLanguage")
            preferencesChanged?()
        }
    }
    var appearance: AppAppearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "interfaceAppearance")
            applyAppearance()
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        let initial = AppLanguage(rawValue: defaults.string(forKey: "interfaceLanguage") ?? "") ?? .english
        language = initial
        appearance = AppAppearance(rawValue: defaults.string(forKey: "interfaceAppearance") ?? "") ?? .system
        labels = PresentationText(catalog: Catalog(language: initial))
    }

    func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
func tr(_ key: String, _ arguments: Any...) -> String {
    Presentation.shared.labels.catalog.text(key, arguments.map { String(describing: $0) })
}

@MainActor
func translated(_ english: String) -> String {
    Presentation.shared.labels.render(english)
}

@MainActor
func localDate(_ date: Date, date style: Date.FormatStyle.DateStyle = .abbreviated,
               time: Date.FormatStyle.TimeStyle = .standard) -> String {
    date.formatted(Date.FormatStyle(date: style, time: time, locale: Presentation.shared.language.locale))
}

enum Palette {
    private static func adaptive(_ light: (Double, Double, Double), _ dark: (Double, Double, Double)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }

    static let canvas = adaptive((0.965, 0.977, 0.976), (0.079, 0.108, 0.126))
    static let sidebar = adaptive((0.912, 0.942, 0.943), (0.104, 0.149, 0.166))
    static let surface = adaptive((1, 1, 1), (0.123, 0.164, 0.185))
    static let accent = adaptive((0.00, 0.423, 0.378), (0.49, 0.892, 0.786))
    static let selected = adaptive((0.797, 0.900, 0.876), (0.12, 0.265, 0.26))
}

struct PreferencesView: View {
    @Bindable private var presentation = Presentation.shared
    let compact: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(tr("Language and appearance")).font(.title2.bold())
            Picker(tr("Language"), selection: $presentation.language) {
                ForEach(AppLanguage.allCases, id: \.self) { language in
                    Text(verbatim: language.name).tag(language)
                }
            }
            .frame(maxWidth: 410)
            Divider()
            Text(tr("Appearance")).font(.headline)
            HStack(alignment: .top, spacing: compact ? 9 : 18) {
                ForEach(AppAppearance.allCases, id: \.self) { option in
                    Button { presentation.appearance = option } label: {
                        VStack(spacing: 9) {
                            ZStack {
                                skin(dark: option == .dark)
                                if option == .system {
                                    skin(dark: true).mask(GeometryReader { proxy in
                                        Rectangle().frame(width: proxy.size.width * 0.5).offset(x: proxy.size.width * 0.5)
                                    })
                                }
                            }
                            .aspectRatio(1.48, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(
                                presentation.appearance == option ? Palette.accent : .secondary.opacity(0.35),
                                lineWidth: presentation.appearance == option ? 2.5 : 1))
                            Text(tr(option.title)).font(.callout).multilineTextAlignment(.center)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(presentation.appearance == option ? .isSelected : [])
                }
            }.frame(maxWidth: 485)
            Spacer()
        }
        .padding(compact ? 17 : 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                    .font(.title2)
                    .foregroundStyle(dark ? Palette.accent : .orange)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.canvas)
            }.environment(\.colorScheme, dark ? .dark : .light)
        }
    }
}
