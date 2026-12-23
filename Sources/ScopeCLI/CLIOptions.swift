// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct CLIOptions {
    enum Mode: String { case report, dashboard, live, watch }
    var mode: Mode = .report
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

    static let help = """
    Usage: makkuro [options]
      With no options, print a full hardware and monitoring report.

    Reports and recorded history:
      makkuro report [--format text|json|csv]
      makkuro sessions [--format text|json|csv]
      makkuro session UUID [--from ISO8601] [--through ISO8601]
              [--port ID] [--device ID] [--metric ID] [--format text|json|csv]
      makkuro diagnoses UUID [--from ISO8601] [--through ISO8601]
              [--format text|json|csv]

      report                  Capture the current hardware report without processes.
      sessions                List recordings saved by the app.
      session                 Export recorded frames, events and findings.
      diagnoses               Export the session's diagnostic findings.
      --format FORMAT         text (default), json, or csv.
      --from, --through       Inclusive times, e.g. 2026-12-23T12:00:00Z.
                              Include a time zone; fractional seconds are accepted.
      --port, --device        Filter by recorded port or device ID.
      --metric               Filter by recorded metric ID.

    History commands read the local database without starting a recording.
    Quote IDs containing spaces. Use the app to start, stop and manage recordings.

    Hardware interfaces and compatibility:
      makkuro interfaces
      makkuro interface-diff BEFORE.json AFTER.json [--format text|json|csv]
      makkuro compatibility [--format text|json|csv]

      interfaces              Capture named hardware fields and write one JSON snapshot.
                              No file is saved. The sample window is 0.75 seconds.
      interface-diff          Compare two local interface JSON files, each at most 16 MB.
                              Match model, chip, system and build metadata; report changes.
      compatibility           Export locally saved compatibility evidence.
                              An empty library produces an empty report.
      --format FORMAT         text (default), json, or csv; interfaces always uses JSON.

    These commands stay offline, never collect processes and never start a CPU load.
    Difference and compatibility commands read files without hardware collection.
    Use the app's Hardware explorer to save evidence, import reports or run a confirmed
    bounded CPU experiment. Output goes to stdout; diagnostics go to stderr.
    Exit codes: 0 success, 64 invalid usage, 65 invalid/oversized interface document,
    66 unreadable interface input, 1 other collection or storage error.

    Monitoring options:

      --json                  Full snapshot JSON; streaming modes use NDJSON.
      --topology [text|json|svg]
                              Export the USB tree (text by default).
      --dashboard             Redraw to fit a terminal; pipe output is plain text.
      --live                  Print every sampled frame.
      --watch                 Print only changes at the displayed precision.
      --interval SECONDS      Streaming interval, 0.1–3600 (default: 2).
      --count N               Stop after N observations, including the first.
                              Watch counts observations even when nothing changes.
      --metrics ID,ID,...      Select metrics in the given order.
      --list-metrics          List metric IDs available on this Mac.
      --processes             Explicitly enable process sampling and output.
      --filter NAME_OR_PID    Filter process names or PIDs (substring match).
      --sort ORDER            cpu|memory|gpu|power|energy|name|pid (default: cpu).
      --limit N               Maximum processes shown (default: 20).
      -h, --help              Show this help.

    Continuous modes are mutually exclusive. Process options require --processes.
    The first monitoring frame follows a 0.75-second counter sampling window.
    With --metrics, JSON contains only selected metrics, states and optional processes.
    Watch JSON contains change records with previous/current formatted values.
    Process CPU % uses one logical CPU as 100%; GPU is ms/s and power is CPU W.
    Unavailable values stay missing. Process paths and arguments are never collected.

    Examples:
      makkuro --dashboard --processes --sort memory
      makkuro --live --json --interval 1 --count 10
      makkuro --watch --metrics cpu,gpu,network.in,network.out
      makkuro --json --processes --filter Safari --limit 5
      makkuro sessions --format json
      makkuro session UUID --port "USB-C 1" --format csv
      makkuro report --format json
      makkuro interfaces > before.json
      makkuro interface-diff before.json after.json --format csv
      makkuro compatibility --format json
    """

    static func parse(_ arguments: [String]) throws -> Self {
        var result = Self()
        var seen: Set<String> = []
        var index = 0
        var selectedMode = false
        func next(_ option: String) throws -> String {
            guard index + 1 < arguments.count else { throw CLIError("\(option) needs a value.") }
            index += 1
            let value = arguments[index]
            guard !value.hasPrefix("--") else { throw CLIError("\(option) needs a value.") }
            return value
        }
        while index < arguments.count {
            let option = arguments[index]
            guard seen.insert(option).inserted else { throw CLIError("Repeated option: \(option)") }
            switch option {
            case "--json": result.json = true
            case "--dashboard", "--live", "--watch":
                guard !selectedMode else { throw CLIError("Choose one of --dashboard, --live, or --watch.") }
                selectedMode = true
                result.mode = Mode(rawValue: String(option.dropFirst(2)))!
            case "--topology":
                result.topology = "text"
                if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("-") {
                    result.topology = try next(option)
                }
                guard ["text", "json", "svg"].contains(result.topology!) else {
                    throw CLIError("--topology expects text, json, or svg.")
                }
            case "--list-metrics": result.listMetrics = true
            case "--interval":
                let raw = try next(option)
                guard let value = Double(raw), value.isFinite, (0.1...3600).contains(value) else {
                    throw CLIError("--interval expects a number from 0.1 to 3600 seconds.")
                }
                result.interval = value
            case "--count":
                guard let value = Int(try next(option)), value > 0 else { throw CLIError("--count expects a positive integer.") }
                result.count = value
            case "--metrics":
                let values = try next(option).split(separator: ",", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard !values.isEmpty, values.allSatisfy({ !$0.isEmpty }), Set(values).count == values.count else {
                    throw CLIError("--metrics expects distinct, comma-separated metric IDs.")
                }
                result.metricIDs = values
            case "--processes": result.processes = true
            case "--filter": result.filter = try next(option)
            case "--sort":
                guard let order = ProcessOrder(rawValue: try next(option)) else {
                    throw CLIError("--sort expects cpu, memory, gpu, power, energy, name, or pid.")
                }
                result.order = order
            case "--limit":
                guard let value = Int(try next(option)), value > 0 else { throw CLIError("--limit expects a positive integer.") }
                result.limit = value
            default: throw CLIError("Unknown option: \(option). Use --help for usage.")
            }
            index += 1
        }
        if result.topology != nil, seen != ["--topology"] {
            throw CLIError("--topology is a standalone export command.")
        }
        if result.listMetrics, seen != ["--list-metrics"] {
            throw CLIError("--list-metrics is a standalone command.")
        }
        if !result.processes, !seen.isDisjoint(with: ["--filter", "--sort", "--limit"]) {
            throw CLIError("--filter, --sort, and --limit require --processes.")
        }
        if result.mode == .report, !seen.isDisjoint(with: ["--interval", "--count"]) {
            throw CLIError("--interval and --count require --dashboard, --live, or --watch.")
        }
        return result
    }
}
