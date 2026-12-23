// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation

enum CLITerminal {
    static var size: (columns: Int, rows: Int)? {
        guard isatty(STDOUT_FILENO) == 1 else { return nil }
        var size = winsize()
        guard ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0, size.ws_row > 0 else { return nil }
        return (Int(size.ws_col), Int(size.ws_row))
    }

    static func clean(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) ? Unicode.Scalar(32)! : scalar
        }))
    }

    static func cleanMultiline(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { clean(String($0)) }.joined(separator: "\n")
    }

    static func displayWidth(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + max(0, Int(wcwidth(wchar_t($1.value)))) }
    }

    static func clipped(_ text: String, to columns: Int) -> String {
        let text = clean(text)
        guard displayWidth(text) > columns else { return text }
        var result = "", occupied = 0
        for character in text {
            let next = displayWidth(String(character))
            guard occupied + next <= max(0, columns - 1) else { break }
            result.append(character)
            occupied += next
        }
        return result + "…"
    }

    static func padded(_ text: String, to columns: Int, leading: Bool = true) -> String {
        let cleanText = clean(text)
        let padding = String(repeating: " ", count: max(0, columns - displayWidth(cleanText)))
        return leading ? padding + cleanText : cleanText + padding
    }
}
