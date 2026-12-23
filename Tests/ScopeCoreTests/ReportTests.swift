// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import Homura
import GriefSeed

@Test func exportPreservesSessionAndEscapesMarker() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try FlightRecorder(url: dir.appendingPathComponent("test.sqlite3"))
    let time = Date(timeIntervalSince1970: 1_779_920_000)
    let session = try await store.start(name: "Quick test", at: time)
    let frame = HistoryFrame(time: time, powerSource: "Battery",
                             readings: [.init(id: "cpu", name: "CPU use", unit: "%", value: 0)])
    let event = DiagnosticEvent(time: time, kind: "power.source", title: "Input changed", detail: "No AC")
    let diagnosis = Diagnosis(time: time, category: "power", title: "PD", cause: "Source change",
                              confidence: "Low", evidence: ["one", "two"], advice: "Inspect", eventIDs: [event.id])
    try await store.append(sessionID: session.id, frame: frame, events: [event], diagnoses: [diagnosis])
    try await store.mark(sessionID: session.id, name: "=Example,\"A\"", at: time)
    try await store.finish(sessionID: session.id, at: time.addingTimeInterval(1))
    let catalog = try await store.catalog(sessionID: session.id)
    #expect(catalog.metrics["cpu"] == "CPU use (%)")
    for format in ReportFormat.allCases {
        let file = dir.appendingPathComponent("result." + format.suffix)
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try await ReportExporter.session(session.id, store: store, format: format) { try handle.write(contentsOf: $0) }
        try handle.close()
        let data = try Data(contentsOf: file)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("Source change"))
        if format == .json {
            let root = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let records = try #require(root["records"] as? [[String: Any]])
            #expect(records.count == 4)
            let metadata = try #require(root["session"] as? [String: Any])
            #expect((metadata["startedAt"] as? String)?.hasSuffix("Z") == true)
            #expect(Set(records.compactMap { $0["type"] as? String }) == ["frame", "event", "diagnosis"])
        } else if format == .csv {
            #expect(text.contains("'=Example,\"\"A\"\""))
            #expect(text.contains("\"cpu\",\"0.0\",\"%\""))
        }
        let findings = try ReportExporter.diagnoses([diagnosis], format: format)
        #expect(String(decoding: findings, as: UTF8.self).contains("Inspect"))
        let out = dir.appendingPathComponent("findings." + format.suffix)
        try Data().write(to: out)
        let stream = try FileHandle(forWritingTo: out)
        try await ReportExporter.recordedFindings(session.id, store: store, format: format) { try stream.write(contentsOf: $0) }
        try stream.close()
        let rows = try Data(contentsOf: out)
        #expect(String(decoding: rows, as: UTF8.self).contains("Inspect"))
        if format == .json { #expect((try JSONSerialization.jsonObject(with: rows) as? [Any])?.count == 1) }
    }
    await store.close()
}

@Test func historySelectionUsesActualSamplesAndMissingStates() {
    let date = Date()
    let a = HistoryFrame(time: date, readings: [.init(id: "cpu", name: "CPU", unit: "%", value: 0)])
    let b = HistoryFrame(time: date.addingTimeInterval(2), thermalState: "Fair")
    let session = RecordingSession(id: UUID(), name: "Report", startedAt: date, endedAt: nil,
                                   lastSampleAt: b.time, frameCount: 2)
    let cpu = DiagnosticEvent(time: date, kind: "test", title: "CPU", detail: "", metricID: "cpu")
    let slice = RecordingSlice(session: session, frames: [a,b], events: [cpu], diagnoses: [])
    let items = HistorySelection(from: b.time).filter(slice)
    #expect(items.frames.count == 1 && items.events.isEmpty)
    #expect(HistorySelection(metricID: "cpu").filter(slice).events.count == 1)
    #expect(HistorySelection(deviceID: "unseen").filter(slice).frames.isEmpty)
    let changes = FrameChange.between(a,b)
    #expect(changes.contains { $0.name == "CPU" && $0.before == "0.0%" && $0.after == nil })
}
