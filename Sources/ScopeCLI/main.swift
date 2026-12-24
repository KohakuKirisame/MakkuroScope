// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation
import Kotodama
import ScopeCore

func writeOutput(_ text: String) throws {
    try writeOutput(Data(text.utf8))
}

func writeOutput(_ data: Data) throws {
    do { try FileHandle.standardOutput.write(contentsOf: data) }
    catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EPIPE) {
        exit(EXIT_SUCCESS)
    }
}

func run(_ options: CLIOptions) async throws {
    let sampler = SnapshotSampler()
    let initial = await sampler.capture(inventory: true, includeProcesses: options.processes)
    if let format = options.topology {
        guard let tree = initial.topology else { throw CLIError(cliText("USB topology unavailable.")) }
        switch format {
        case "json": try writeOutput(String(decoding: try tree.jsonData(), as: UTF8.self) + "\n")
        case "svg": try writeOutput(CLITerminal.cleanMultiline(tree.svgDocument) + "\n")
        default: try writeOutput(CLITerminal.cleanMultiline(tree.textReport) + "\n")
        }
        return
    }
    if options.listMetrics {
        try writeOutput("ID\t" + cliText("Unit") + "\t" + cliText("Description") + "\n" + initial.metrics.map { "\(CLITerminal.clean($0.id))\t\($0.unit.rawValue)\t\(CLITerminal.clean(cliRender($0.name)))" }.joined(separator: "\n") + "\n")
        return
    }
    try await Task.sleep(for: .seconds(0.75))
    var observed = 0
    var previous: [String: CLIObservation] = [:]
    var knownMetrics: [String: Metric] = [:]
    while true {
        let started = ContinuousClock.now
        let snapshot = await sampler.capture(includeProcesses: options.processes)
        let frame = try CLIFrame(snapshot: snapshot, options: options, knownMetrics: knownMetrics)
        if let inspection = options.inspection {
            try writeOutput(frame.inspect(inspection) + "\n")
            return
        }
        if options.metricIDs != nil {
            for metric in frame.metrics { knownMetrics[metric.id] = metric.unavailable }
        }
        observed += 1
        if options.mode == .watch {
            let changes = CLIChange.compare(previous: previous, current: frame.observations)
            if !changes.isEmpty {
                if options.json {
                    try writeOutput(CLIJSON.encode(CLIChangeFrame(capturedAt: snapshot.capturedAt, observation: observed, changes: changes)) + "\n")
                } else {
                    try writeOutput(frame.changeText(changes, observation: observed) + "\n")
                }
            }
            previous = frame.observations
        } else if options.json {
            try writeOutput(frame.json(pretty: options.mode == .report) + "\n")
        } else if options.mode == .report, options.metricIDs == nil {
            try writeOutput(frame.fullReport + "\n")
        } else if options.mode == .dashboard, let size = CLITerminal.size {
            try writeOutput("\u{1B}[H\u{1B}[2J" + frame.dashboard(width: size.columns, height: size.rows) + "\n")
        } else {
            try writeOutput(frame.monitorText + "\n\n")
        }
        if options.mode == .report || options.count.map({ observed >= $0 }) == true { return }
        try await ContinuousClock().sleep(until: started.advanced(by: .seconds(options.interval)))
    }
}

signal(SIGPIPE, SIG_IGN)
setlocale(LC_CTYPE, "")
let arguments = Array(CommandLine.arguments.dropFirst())
await CLIText.context.withValue(PresentationText(catalog: Catalog(language: CLIText.preferredLanguage(in: arguments)))) {
    do {
        let command: CLICommand
        do {
            let commandArguments = try CLIText.removingLanguage(from: arguments)
            if commandArguments.contains("--help") || commandArguments.contains("-h") {
                try writeOutput(CLIOptions.help + "\n")
                return
            }
            command = try CLICommand.parse(commandArguments)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            FileHandle.standardError.write(Data(("makkuro: " + CLITerminal.clean(error is CLIError ? message : cliRender(message)) + "\n"
                + cliText("Use --help for usage.") + "\n").utf8))
            exit(64)
        }
        switch command {
        case .monitoring(let options): try await run(options)
        case .reporting(let options): try await run(options)
        case .interfaces(let options): try await run(options)
        }
    } catch is CancellationError {
        exit(EXIT_SUCCESS)
    } catch let error as CLIInterfaceError {
        FileHandle.standardError.write(Data(("makkuro: " + CLITerminal.clean(cliRender(error.message)) + "\n").utf8))
        exit(error.exitCode)
    } catch {
        let description = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        FileHandle.standardError.write(Data(("makkuro: " + CLITerminal.clean(error is CLIError ? description : cliRender(description)) + "\n").utf8))
        exit(EXIT_FAILURE)
    }
}
