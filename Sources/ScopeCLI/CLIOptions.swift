// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct CLIOptions {
    enum Mode: String { case report, dashboard, live, watch }
    enum Inspection: String { case ports, cables, cards, displays }
    var mode: Mode = .report
    var inspection: Inspection?
    var json = false
    var topology: String?
    var listMetrics = false
    var interval: Double = 2
    var count: Int?
    var metricIDs: [String]?
    var processes = false
    var filter = ""
    var order: ProcessOrder = .cpu
    var limit = 20

    static var help: String { CLIHelp.text }

    static func parse(_ arguments: [String]) throws -> Self {
        var result = Self()
        var seen: Set<String> = []
        var index = 0
        var selectedMode = false
        func next(_ option: String) throws -> String {
            guard index + 1 < arguments.count else { throw CLIError(cliText("{0} needs a value.", option)) }
            index += 1
            let value = arguments[index]
            guard !value.hasPrefix("--") else { throw CLIError(cliText("{0} needs a value.", option)) }
            return value
        }
        while index < arguments.count {
            let option = arguments[index]
            guard seen.insert(option).inserted else { throw CLIError(cliText("Repeated option: {0}.", option)) }
            switch option {
            case "--json": result.json = true
            case "--inspect":
                guard let inspection = Inspection(rawValue: try next(option)) else {
                    throw CLIError(cliText("--inspect expects ports, cables, cards, or displays."))
                }
                result.inspection = inspection
            case "--dashboard", "--live", "--watch":
                guard !selectedMode else { throw CLIError(cliText("Choose one of --dashboard, --live, or --watch.")) }
                selectedMode = true
                result.mode = Mode(rawValue: String(option.dropFirst(2)))!
            case "--topology":
                result.topology = "text"
                if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("-") {
                    result.topology = try next(option)
                }
                guard ["text", "json", "svg"].contains(result.topology!) else {
                    throw CLIError(cliText("--topology expects text, json, or svg."))
                }
            case "--list-metrics": result.listMetrics = true
            case "--interval":
                let raw = try next(option)
                guard let value = Double(raw), value.isFinite, (0.1...3600).contains(value) else {
                    throw CLIError(cliText("--interval expects a number from 0.1 to 3600 seconds."))
                }
                result.interval = value
            case "--count":
                guard let value = Int(try next(option)), value > 0 else { throw CLIError(cliText("--count expects a positive integer.")) }
                result.count = value
            case "--metrics":
                let values = try next(option).split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard !values.isEmpty, values.allSatisfy({ !$0.isEmpty }), Set(values).count == values.count else {
                    throw CLIError(cliText("--metrics expects distinct, comma-separated metric IDs."))
                }
                result.metricIDs = values
            case "--processes": result.processes = true
            case "--filter": result.filter = try next(option)
            case "--sort":
                guard let order = ProcessOrder(rawValue: try next(option)) else {
                    throw CLIError(cliText("--sort expects cpu, memory, gpu, power, energy, name, or pid."))
                }
                result.order = order
            case "--limit":
                guard let value = Int(try next(option)), value > 0 else { throw CLIError(cliText("--limit expects a positive integer.")) }
                result.limit = value
            default: throw CLIError(cliText("Unknown option: {0}. Use --help for usage.", option))
            }
            index += 1
        }
        if result.topology != nil, seen != ["--topology"] {
            throw CLIError(cliText("--topology is a standalone export command."))
        }
        if result.inspection != nil, !seen.isSubset(of: ["--inspect", "--json"]) {
            throw CLIError(cliText("--inspect only accepts --json and --language."))
        }
        if result.listMetrics, seen != ["--list-metrics"] {
            throw CLIError(cliText("--list-metrics is a standalone command."))
        }
        if !result.processes, !seen.isDisjoint(with: ["--filter", "--sort", "--limit"]) {
            throw CLIError(cliText("--filter, --sort, and --limit require --processes."))
        }
        if result.mode == .report, !seen.isDisjoint(with: ["--interval", "--count"]) {
            throw CLIError(cliText("--interval and --count require --dashboard, --live, or --watch."))
        }
        return result
    }
}
