// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import GriefSeed
import Homura
import ScopeCore

enum ReportContent: Sendable {
    case snapshot(Snapshot)
    case session(UUID, FlightRecorder, HistorySelection)
    case diagnoses([Diagnosis])
    case recordedFindings(UUID, FlightRecorder, HistorySelection)

    var title: String {
        switch self {
        case .snapshot: "Snapshot"
        case .session: "Session"
        case .diagnoses, .recordedFindings: "Findings"
        }
    }

    /// Keep a failed export from replacing an existing report or leaving a partial file.
    nonisolated func save(to destination: URL, format: ReportFormat) async throws {
        let directory = destination.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".MakkuroScope-\(UUID().uuidString).tmp")
        let manager = FileManager.default
        guard manager.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? manager.removeItem(at: temporary) }
        let output = try FileHandle(forWritingTo: temporary)
        do {
            switch self {
            case .snapshot(let snapshot):
                try output.write(contentsOf: ReportExporter.snapshot(snapshot, format: format))
            case .diagnoses(let findings):
                try output.write(contentsOf: ReportExporter.diagnoses(findings, format: format))
            case .recordedFindings(let id, let store, let selection):
                try await ReportExporter.recordedFindings(id, store: store, selection: selection, format: format) { part in
                    try output.write(contentsOf: part)
                }
            case .session(let id, let store, let selection):
                try await ReportExporter.session(id, store: store, selection: selection, format: format) { part in
                    try output.write(contentsOf: part)
                }
            }
            try output.synchronize()
            try output.close()
        } catch {
            try? output.close()
            throw error
        }
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: destination)
        }
    }
}

struct ReportMenu: View {
    private enum Source {
        case current(Monitor)
        case fixed(ReportContent)
    }
    private let source: Source
    init(monitor: Monitor) { source = .current(monitor) }
    init(report: ReportContent) { source = .fixed(report) }
    @State private var failure: String?
    @State private var writing = false

    private var exportTitle: String {
        switch source {
        case .current, .fixed(.snapshot): tr("Export Snapshot")
        case .fixed(.session): tr("Export Session")
        case .fixed(.diagnoses), .fixed(.recordedFindings): tr("Export Findings")
        }
    }

    var body: some View {
        Menu {
            ForEach(ReportFormat.allCases, id: \.self) { format in
                Button(translated(format.label) + "…") { choose(format) }
            }
        } label: {
            Label(writing ? tr("Saving…") : exportTitle, systemImage: "square.and.arrow.up")
        }
        .fixedSize()
        .disabled(writing)
        .alert(tr("Export failed"), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(tr("OK")) { failure = nil }
        } message: { Text(translated(failure ?? "")) }
    }

    private func choose(_ format: ReportFormat) {
        // Freeze the latest completed sample when a format is chosen.
        let report: ReportContent
        switch source {
        case .current(let monitor):
            guard let snapshot = monitor.snapshot else { return }
            report = .snapshot(snapshot)
        case .fixed(let content): report = content
        }
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "MakkuroScope-" + report.title + "." + format.suffix
        panel.allowedContentTypes = [format == .json ? .json : format == .csv ? .commaSeparatedText : .plainText]
        panel.message = tr("Reports can include device names, hardware routes and session notes.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writing = true
        Task {
            defer { writing = false }
            do { try await report.save(to: url, format: format) }
            catch { failure = error.localizedDescription }
        }
    }
}
