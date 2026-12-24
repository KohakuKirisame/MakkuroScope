// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Supports existing English event records without changing the recorder or comparing
/// translated text in a diagnostic rule. Apply only at the UI boundary.
public struct PresentationText: Sendable {
    public let catalog: Catalog
    private let templates: [Template]
    private let prefixes: [String]
    private let suffixes: [String]

    public init(catalog: Catalog) {
        self.catalog = catalog
        let keys = catalog.strings.keys.sorted { $0.count > $1.count }
        templates = catalog.language == .english ? [] : keys.compactMap(Template.init)
        prefixes = keys.filter { ($0.hasSuffix(" ") || $0.hasSuffix("0x")) && !$0.hasPrefix(" ") && $0.count > 5 }
        suffixes = keys.filter { $0.hasPrefix(" ") && !$0.hasSuffix(" ") }
    }

    public func render(_ value: String) -> String {
        guard catalog.language != .english else { return value }
        return translate(value, depth: 0)
    }

    private func translate(_ value: String, depth: Int) -> String {
        if let translated = catalog.strings[value] { return translated }
        guard !value.isEmpty, depth < 4 else { return value }
        func part(_ raw: String) -> String { translate(raw, depth: depth + 1) }
        if value.contains("\n") { return value.components(separatedBy: "\n").map(part).joined(separator: "\n") }
        guard value.count <= 4096 else { return value }
        if let literal = catalog.strings[value.lowercased()] { return literal }
        if value.allSatisfy({ $0.isNumber || " .,%+−-°/".contains($0) }) { return value }
        if let upper = value.first?.uppercased(), let literal = catalog.strings[upper + value.dropFirst()] { return literal }
        for item in templates where value.contains(item.anchor) {
            if let fields = item.match(value) { return catalog.text(item.key, fields.map(part)) }
        }
        if let prefix = prefixes.first(where: { value.hasPrefix($0) }) {
            return catalog.text(prefix) + part(String(value.dropFirst(prefix.count)))
        }
        for separator in [" · ", " → ", ": "] where value.contains(separator) {
            return value.components(separatedBy: separator).map(part).joined(separator: separator)
        }
        if let suffix = suffixes.first(where: { value.hasSuffix($0) }) {
            return part(String(value.dropLast(suffix.count))) + catalog.text(suffix)
        }
        return value
    }

    /// Literal delimiters only. Captures are never used as format strings or patterns.
    private struct Template: Sendable {
        let key: String
        let blocks: [String]
        let anchor: String
        init?(_ key: String) {
            guard key.contains("{0}"), !key.contains("\n") else { return nil }
            var blocks: [String] = []
            var remainder = key[...]
            while let boundary = remainder.range(of: "{\(blocks.count)}") {
                blocks.append(String(remainder[..<boundary.lowerBound]))
                remainder = remainder[boundary.upperBound...]
            }
            blocks.append(String(remainder))
            guard let anchor = blocks.max(by: { $0.count < $1.count }), anchor.count >= 4 else { return nil }
            self.key = key
            self.blocks = blocks
            self.anchor = anchor
        }

        func match(_ input: String) -> [String]? {
            guard let first = blocks.first, let last = blocks.last, input.hasPrefix(first), input.hasSuffix(last),
                  input.count >= first.count + last.count else { return nil }
            var rest = input.dropFirst(first.count).dropLast(last.count)
            var args: [String] = []
            for block in blocks.dropFirst().dropLast() {
                guard !block.isEmpty, let range = rest.range(of: block) else { return nil }
                args.append(String(rest[..<range.lowerBound]))
                rest = rest[range.upperBound...]
            }
            args.append(String(rest))
            return args
        }
    }
}
