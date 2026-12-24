// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Kotodama

/// CLI language is scoped to one invocation and never reads or writes GUI preferences.
enum CLIText {
    static let context = TaskLocal(wrappedValue: PresentationText(catalog: Catalog(language: .system())))
    static var catalog: Catalog { context.get().catalog }

    static func preferredLanguage(in arguments: [String]) -> AppLanguage {
        for (index, argument) in arguments.enumerated() where argument == "--language" {
            if arguments.indices.contains(index + 1), let language = AppLanguage(rawValue: arguments[index + 1]) {
                return language
            }
        }
        return .system()
    }

    static func removingLanguage(from arguments: [String]) throws -> [String] {
        var result: [String] = []
        var index = 0
        var seen = false
        while index < arguments.count {
            if arguments[index] == "--language" {
                guard !seen else { throw CLIError(cliText("Repeated option: {0}.", "--language")) }
                seen = true
                guard arguments.indices.contains(index + 1), !arguments[index + 1].hasPrefix("--") else {
                    throw CLIError(cliText("{0} needs a value.", "--language"))
                }
                guard arguments[index + 1] == "system" || AppLanguage(rawValue: arguments[index + 1]) != nil else {
                    throw CLIError(cliText("--language expects system, en, zh-Hans, zh-Hant, fr, de, ja, or es."))
                }
                index += 2
            } else {
                result.append(arguments[index])
                index += 1
            }
        }
        return result
    }
}

func cliText(_ key: String, _ arguments: String...) -> String {
    CLIText.catalog.text(key, arguments)
}

func cliRender(_ value: String) -> String {
    CLIText.context.get().render(value)
}
