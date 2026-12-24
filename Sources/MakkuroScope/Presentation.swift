// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import Kotodama

@MainActor @Observable
final class Presentation {
    static let shared = Presentation()
    private(set) var labels: PresentationText
    var lineDeck = LineDeck()
    var aboutLineID: String?

    func showAbout() {
        aboutLineID = lineDeck.draw(from: labels.catalog.lines)
    }
    var preferencesChanged: (() -> Void)?

    var language: AppLanguage { labels.catalog.language }
    var languageOverride: AppLanguage? {
        didSet {
            guard languageOverride != oldValue else { return }
            if let languageOverride {
                UserDefaults.standard.set(languageOverride.rawValue, forKey: "interfaceLanguage")
            } else {
                UserDefaults.standard.removeObject(forKey: "interfaceLanguage")
            }
            resolveLanguage()
        }
    }

    func resolveLanguage() {
        let choice = languageOverride ?? .system()
        guard language != choice else { return }
        labels = PresentationText(catalog: Catalog(language: choice))
        preferencesChanged?()
    }

    var appearance: AppAppearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: "interfaceAppearance")
            applyAppearance()
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        let initial = AppLanguage(rawValue: defaults.string(forKey: "interfaceLanguage") ?? "")
        languageOverride = initial
        appearance = AppAppearance(rawValue: defaults.string(forKey: "interfaceAppearance") ?? "") ?? .system
        labels = PresentationText(catalog: Catalog(language: initial ?? .system()))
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
