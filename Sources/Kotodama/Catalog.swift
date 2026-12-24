// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

public enum AppLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case simplified = "zh-Hans"
    case traditional = "zh-Hant"
    case french = "fr"
    case german = "de"
    case japanese = "ja"
    case spanish = "es"

    public var name: String {
        switch self {
        case .english: "English"
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .french: "Français"
        case .german: "Deutsch"
        case .japanese: "日本語"
        case .spanish: "Español"
        }
    }

    public var locale: Locale { Locale(identifier: rawValue) }

    /// Honor the primary system language. English is the default for an
    /// unsupported language even when a secondary preference is supported.
    public static func system(_ preferred: [String] = Locale.preferredLanguages) -> Self {
        guard let identifier = preferred.first else { return .english }
        let language = Locale.Language(identifier: identifier)
        if language.languageCode?.identifier == "zh" {
            return language.script?.identifier == "Hant" ? .traditional : .simplified
        }
        return language.languageCode.flatMap { Self(rawValue: $0.identifier) } ?? .english
    }
}

public enum AppAppearance: String, CaseIterable, Sendable {
    case system, light, dark

    public var title: String {
        switch self {
        case .system: "Follow System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

extension Bundle {
    static var kotodama: Bundle { main.bundleURL.pathExtension == "app" ? .main : .module }
}

/// Read the resolved localization independently of the bundle's fallback chain.
/// Machine-readable data stays in its original form.
public struct Catalog: Sendable {
    public let language: AppLanguage
    public let strings: [String: String]
    public let lines: [String: String]

    public init(language: AppLanguage) {
        self.language = language
        let bundle = Bundle.kotodama
        let folder = language.rawValue
        func load(_ table: String) -> [String: String] {
            guard let url = bundle.resourceURL?.appendingPathComponent(folder + ".lproj")
                .appendingPathComponent(table + ".strings"),
                let data = try? Data(contentsOf: url),
                let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            else { return [:] }
            return values
        }
        strings = load("Localizable")
        lines = load("Makkuro")
    }

    public func text(_ key: String, _ arguments: [String] = []) -> String {
        let template = strings[key] ?? key
        guard !arguments.isEmpty else { return template }
        // Substitute in a single pass so user-provided cable names containing braces
        // or percent signs can never be interpreted as a second format string.
        var result = ""
        var start = template.startIndex
        while let open = template[start...].firstIndex(of: "{"),
              let end = template[open...].firstIndex(of: "}") {
            result += template[start..<open]
            if let index = Int(template[template.index(after: open)..<end]), arguments.indices.contains(index) {
                result += arguments[index]
            } else {
                result += template[open...end]
            }
            start = template.index(after: end)
        }
        result += template[start...]
        return result
    }
}
