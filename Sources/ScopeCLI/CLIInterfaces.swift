// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import ScopeCore
import Sibyl
import Rebellion

struct CLIInterfaceError: Error, LocalizedError {
    let message: String
    let exitCode: Int32
    var errorDescription: String? { message }
}

struct CLIInterfaceOptions {
    enum Command: String { case interfaces, interfaceDiff = "interface-diff", compatibility }
    let command: Command
    var files: [String] = []
    var format: RebellionFormat = .text

    static func parse(_ command: Command, arguments: [String]) throws -> Self {
        var result = Self(command: command)
        if command == .interfaces {
            guard arguments.isEmpty else { throw CLIError(cliText("interfaces takes no options and writes one JSON snapshot.")) }
            result.format = .json
            return result
        }
        var index = 0
        if command == .interfaceDiff {
            guard arguments.count >= 2, !arguments[0].hasPrefix("-"), !arguments[1].hasPrefix("-"),
                  !arguments[0].isEmpty, !arguments[1].isEmpty else {
                throw CLIError(cliText("interface-diff requires BEFORE.json and AFTER.json."))
            }
            result.files = Array(arguments.prefix(2)); index = 2
        }
        var seenFormat = false
        while index < arguments.count {
            guard arguments[index] == "--format" else { throw CLIError(cliText("Unknown option for {0}: {1}.", command.rawValue, arguments[index])) }
            guard !seenFormat else { throw CLIError(cliText("Repeated option: {0}.", "--format")) }
            guard index + 1 < arguments.count, let format = RebellionFormat(rawValue: arguments[index + 1]) else {
                throw CLIError(cliText("--format expects text, json, or csv."))
            }
            result.format = format; seenFormat = true; index += 2
        }
        return result
    }
}

func run(_ options: CLIInterfaceOptions) async throws {
    let output: Data
    switch options.command {
    case .interfaces:
        let sampler = SnapshotSampler(pollInventory: false)
        _ = await sampler.capture(inventory: true, includeProcesses: false)
        try await Task.sleep(for: .seconds(0.75))
        let snapshot = await sampler.capture(includeProcesses: false)
        output = try InterfaceExplorer.capture(snapshot: snapshot).jsonData()
    case .interfaceDiff:
        let before = try readInterfaceDocument(options.files[0])
        let after = try readInterfaceDocument(options.files[1])
        output = try CompatibilityReport.export(InterfaceDiff.compare(before: before, after: after), format: options.format)
    case .compatibility:
        let store = RebellionStore()
        output = try await store.exportCompatibility(format: options.format)
    }
    try writeOutput(output)
    if output.last != 0x0A { try writeOutput("\n") }
}

private func readInterfaceDocument(_ path: String) throws -> InterfaceSnapshot {
    let limit = 16_000_000
    let url = URL(fileURLWithPath: path)
    let data: Data
    do {
        let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard metadata.isRegularFile == true else {
            throw CLIInterfaceError(message: "Interface inputs must be regular local JSON files.", exitCode: 66)
        }
        guard let size = metadata.fileSize, size <= limit else {
            throw CLIInterfaceError(message: "Each interface snapshot must be at most 16 MB.", exitCode: 65)
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CLIInterfaceError(message: "Interface input exceeds 16 MB.", exitCode: 65) }
    } catch let error as CLIInterfaceError { throw error }
    catch { throw CLIInterfaceError(message: "Cannot read an interface input file. Check its location and permissions.", exitCode: 66) }
    do { return try InterfaceSnapshot.decode(data) }
    catch {
        let detail = (error as? InterfaceError)?.errorDescription ?? "The document is not a supported MakkuroScope interface snapshot."
        throw CLIInterfaceError(message: detail, exitCode: 65)
    }
}
