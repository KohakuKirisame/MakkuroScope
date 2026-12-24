// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import ScopeCore
import GriefSeed
import Homura

enum CLICommand {
    case monitoring(CLIOptions)
    case reporting(CLIReportOptions)
    case interfaces(CLIInterfaceOptions)

    static func parse(_ arguments: [String]) throws -> Self {
        if let first = arguments.first, let command = CLIInterfaceOptions.Command(rawValue: first) {
            return .interfaces(try CLIInterfaceOptions.parse(command, arguments: Array(arguments.dropFirst())))
        }
        if let first = arguments.first, let command = CLIReportOptions.Command(rawValue: first) {
            return .reporting(try CLIReportOptions.parse(command, arguments: Array(arguments.dropFirst())))
        }
        if let first = arguments.first, !first.hasPrefix("-") {
            throw CLIError(cliText("Unknown command: {0}.", first))
        }
        return .monitoring(try CLIOptions.parse(arguments))
    }
}

struct CLIReportOptions {
    enum Command: String { case report, sessions, session, diagnoses }
    let command: Command
    var sessionID: UUID?
    var selection = HistorySelection()
    var format: ReportFormat = .text

    static func parse(_ command: Command, arguments: [String]) throws -> Self {
        var result = Self(command: command)
        var index = 0
        if command == .session || command == .diagnoses {
            guard let raw = arguments.first, let id = UUID(uuidString: raw) else {
                throw CLIError(cliText("{0} requires a session UUID. Use makkuro sessions to list recordings.", command.rawValue))
            }
            result.sessionID = id
            index = 1
        }
        var seen: Set<String> = []
        var allowed: Set<String> = ["--format"]
        if command == .session || command == .diagnoses { allowed.formUnion(["--from", "--through"]) }
        if command == .session { allowed.formUnion(["--port", "--device", "--metric"]) }
        while index < arguments.count {
            let option = arguments[index]
            guard allowed.contains(option) else { throw CLIError(cliText("Unknown option for {0}: {1}.", command.rawValue, option)) }
            guard seen.insert(option).inserted else { throw CLIError(cliText("Repeated option: {0}.", option)) }
            guard index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") else {
                throw CLIError(cliText("{0} needs a value.", option))
            }
            let value = arguments[index + 1]
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError(cliText("{0} needs a nonempty value.", option))
            }
            switch option {
            case "--format":
                guard let format = ReportFormat(rawValue: value) else { throw CLIError(cliText("--format expects text, json, or csv.")) }
                result.format = format
            case "--from": result.selection.from = try date(value, option: option)
            case "--through": result.selection.through = try date(value, option: option)
            case "--port": result.selection.portID = value
            case "--device": result.selection.deviceID = value
            case "--metric": result.selection.metricID = value
            default: break
            }
            index += 2
        }
        if let from = result.selection.from, let through = result.selection.through, from > through {
            throw CLIError(cliText("--through must be on or after --from."))
        }
        return result
    }

    private static func date(_ raw: String, option: String) throws -> Date {
        let invalid = CLIError(cliText("{0} expects an ISO 8601 timestamp with a time zone, such as 2026-12-23T12:00:00Z.", option))
        let pattern = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})\z"#
        guard raw.range(of: pattern, options: .regularExpression) != nil else { throw invalid }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if raw.contains(".") { formatter.formatOptions.insert(.withFractionalSeconds) }
        if !raw.hasSuffix("Z") {
            let offset = String(raw.suffix(6))
            guard let hours = Int(offset.dropFirst().prefix(2)), hours <= 23,
                  let minutes = Int(offset.suffix(2)), minutes <= 59 else { throw invalid }
            let seconds = (hours * 3_600 + minutes * 60) * (offset.hasPrefix("-") ? -1 : 1)
            guard let zone = TimeZone(secondsFromGMT: seconds) else { throw invalid }
            formatter.timeZone = zone
        }
        guard let parsed = formatter.date(from: raw), formatter.string(from: parsed).prefix(19) == raw.prefix(19) else {
            throw invalid
        }
        return parsed
    }
}

func run(_ options: CLIReportOptions, historyURL: URL = FlightRecorder.defaultURL) async throws {
    func emit(_ data: Data) throws {
        try writeOutput(data)
        if options.format == .json { try writeOutput("\n") }
    }
    if options.command == .report {
        let sampler = SnapshotSampler()
        _ = await sampler.capture(inventory: true, includeProcesses: false)
        try await Task.sleep(for: .seconds(0.75))
        let snapshot = await sampler.capture(includeProcesses: false)
        try emit(ReportExporter.snapshot(snapshot, format: options.format))
        return
    }
    let store = try FlightRecorder(url: historyURL, readOnly: true)
    do {
        switch options.command {
        case .sessions:
            try emit(ReportExporter.sessions(try await store.sessions(), format: options.format))
        case .session:
            guard let id = options.sessionID else { throw CLIError(cliText("A session UUID is required.")) }
            try await ReportExporter.session(id, store: store, selection: options.selection, format: options.format) { data in
                try writeOutput(data)
            }
        case .diagnoses:
            guard let id = options.sessionID else { throw CLIError(cliText("A session UUID is required.")) }
            try await ReportExporter.recordedFindings(id, store: store, selection: options.selection, format: options.format) { data in
                try writeOutput(data)
            }
        case .report: break
        }
        await store.close()
    } catch {
        await store.close()
        throw error
    }
}
