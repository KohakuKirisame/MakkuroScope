// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import Kotodama

@Test func packagedLanguageTablesHaveIdenticalKeysAndArguments() throws {
    let source = Catalog(language: .english)
    #expect(source.strings.count > 1_400)
    #expect(source.lines.count == 75)
    let placeholder = try NSRegularExpression(pattern: #"\{\d+\}|%[0-9.+-]*[dfg@]"#)
    func tokens(_ text: String) -> [String] {
        placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .map { (text as NSString).substring(with: $0.range) }.sorted()
    }
    for language in AppLanguage.allCases {
        let catalog = Catalog(language: language)
        #expect(catalog.strings.keys == source.strings.keys)
        #expect(catalog.lines.keys == source.lines.keys)
        #expect(Set(catalog.lines.values).count == source.lines.count)
        for (key, value) in catalog.strings {
            if value.isEmpty || tokens(key) != tokens(value) {
                Issue.record("Invalid translation for \(language.rawValue) / \(key)")
            }
        }
        let first = catalog.text("Delete {0} and its history?", ["test {1} 100%"])
        #expect(first.contains("test {1} 100%"))
        let label = PresentationText(catalog: catalog).render("USB-C 1 connected")
        #expect(label.contains("USB-C 1"))
        if language != .english {
            #expect(label != "USB-C 1 connected")
            #expect(catalog.text("Language") != "Language")
        }
    }
}

@Test func shuffleBagIncludesAllSevenUniversesAndDoesNotRepeat() {
    var deck = LineDeck()
    let catalog = Catalog(language: .simplified)
    let all = (0..<catalog.lines.count).compactMap { _ in deck.draw(from: catalog.lines) }
    #expect(Set(all) == Set(catalog.lines.keys))
    #expect(deck.draw(from: catalog.lines) != all.last)
    for name in ["Lord of Dawn", "Nagisa Shiota", "Kiriko Kamori", "Gen Urobuchi", "Jun Maeda",
                 "Akihito Tsukushi", "Hayao Miyazaki", "Monster Hunter", "Overwatch", "Touhou Project"] {
        #expect(all.filter { $0.hasSuffix("." + name) }.count >= 6)
    }
}

@Test func companionUsesStatusPriorityAndPreservesMissingReadings() {
    func state(_ thermal: String? = nil, recording: Bool = false, testing: Bool = false,
               battery: Int? = nil, charging: Bool? = nil, cpu: Double? = nil, inspecting: Bool = false,
               diagnostic: Bool = false, active: Bool = true, dark: Bool = false) -> CompanionMood {
        .resolve(thermal: thermal, testing: testing, recording: recording, charging: charging,
                 battery: battery, cpu: cpu, inspecting: inspecting, diagnostic: diagnostic, active: active, dark: dark)
    }
    #expect(state() == .scout)
    #expect(state("Serious", recording: true, testing: true) == .hot)
    #expect(state(recording: true, testing: true) == .driveTest)
    #expect(state(recording: true) == .recording)
    #expect(state(battery: 10, charging: false) == .lowBattery)
    #expect(state(battery: 10, charging: true) == .charging)
    #expect(state(cpu: 90) == .busy)
    #expect(state(inspecting: true) == .inspect)
    #expect(state(diagnostic: true) == .diagnostic)
    #expect(state(active: false) == .rest)
    #expect(state(cpu: 3, dark: true) == .rest)
}

@Test func systemLanguageUsesOnlyThePrimaryChoiceAndRespectsChineseScripts() {
    #expect(AppLanguage.system(["zh-HK"]) == .traditional)
    #expect(AppLanguage.system(["zh-Hant-NL"]) == .traditional)
    #expect(AppLanguage.system(["zh-Hans-TW"]) == .simplified)
    #expect(AppLanguage.system(["zh_CN"]) == .simplified)
    #expect(AppLanguage.system(["fr-CA"]) == .french)
    #expect(AppLanguage.system(["es-MX"]) == .spanish)
    #expect(AppLanguage.system(["de-AT"]) == .german)
    #expect(AppLanguage.system(["ja-JP"]) == .japanese)
    #expect(AppLanguage.system(["nl-NL", "fr-FR"]) == .english)
    #expect(AppLanguage.system([]) == .english)
}
