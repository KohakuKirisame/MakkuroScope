// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Testing
import GriefSeed
import Homura

@Suite("Flight Recorder")
struct RecorderTests {
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func queriesDoNotCreateHistory() async throws {
        let files = RecorderTestFiles()
        defer { files.remove() }
        let recorder = try FlightRecorder(url: files.database)
        let reader = try FlightRecorder(url: files.database, readOnly: true)
        #expect(try await recorder.sessions().isEmpty)
        #expect(try await reader.sessions().isEmpty)
        do {
            _ = try await reader.start(name: "Blocked", at: epoch)
            Issue.record("A read-only recorder started a session.")
        } catch FlightRecorderError.readOnly {}
        do {
            _ = try await reader.load(sessionID: UUID())
            Issue.record("A missing session was returned.")
        } catch FlightRecorderError.sessionNotFound {}
        #expect(!FileManager.default.fileExists(atPath: files.directory.path))
    }

    @Test func reopeningPreservesUnfinishedSessionAndMissingReadings() async throws {
        let files = RecorderTestFiles()
        defer { files.remove() }
        let recorder = try FlightRecorder(url: files.database)
        let session = try await recorder.start(name: "Cable investigation", at: epoch)
        let frame = HistoryFrame(time: epoch, readings: [
            .init(id: "power", name: "Measured power", unit: "W", value: 0),
        ])
        try await recorder.append(sessionID: session.id, frame: frame, events: [], diagnoses: [])
        await recorder.close()

        let reader = try FlightRecorder(url: files.database, readOnly: true)
        let saved = try await reader.load(sessionID: session.id)
        #expect(saved.session.name == "Cable investigation")
        #expect(saved.session.endedAt == nil)
        #expect(saved.session.frameCount == 1)
        #expect(saved.session.lastSampleAt == epoch)
        #expect(saved.frames.first?.readings.first?.value == 0)
        #expect(saved.frames.first?.ports == nil)
        #expect(saved.frames.first?.charging == nil)
        #expect(saved.frames.first?.memoryPressure == nil)
        let attributes = try FileManager.default.attributesOfItem(atPath: files.database.path)
        let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
        #expect(permissions.intValue & 0o777 == 0o600)
        do {
            try await reader.delete(sessionID: session.id)
            Issue.record("A read-only recorder deleted history.")
        } catch FlightRecorderError.readOnly {}
        await reader.close()

        let reopened = try FlightRecorder(url: files.database)
        try await reopened.append(sessionID: session.id, frame: .init(time: epoch.addingTimeInterval(2)), events: [], diagnoses: [])
        try await reopened.finish(sessionID: session.id, at: epoch.addingTimeInterval(3))
        #expect(try await reopened.sessions().first?.endedAt == epoch.addingTimeInterval(3))
        await reopened.close()
    }

    @Test func boundedQueryIncludesEdgesAndDeduplicatesEvents() async throws {
        let files = RecorderTestFiles()
        defer { files.remove() }
        let recorder = try FlightRecorder(url: files.database)
        let session = try await recorder.start(name: "Range", at: epoch)
        let event = DiagnosticEvent(time: epoch.addingTimeInterval(2), kind: "disconnect", title: "Disconnected",
                                    detail: "Observed", portID: "USB-C 1")
        let diagnosis = Diagnosis(time: epoch.addingTimeInterval(4), category: "connection", title: "Connection changed",
                                  cause: "Unconfirmed", confidence: "Low", evidence: ["Observed disconnect"],
                                  advice: "Check the connection", eventIDs: [event.id])
        for offset in [0.0, 2.0, 4.0, 6.0] {
            try await recorder.append(sessionID: session.id, frame: .init(time: epoch.addingTimeInterval(offset)),
                                      events: [event], diagnoses: [diagnosis])
        }
        let slice = try await recorder.load(sessionID: session.id, from: epoch.addingTimeInterval(2), through: epoch.addingTimeInterval(4))
        #expect(slice.frames.map(\.time) == [epoch.addingTimeInterval(2), epoch.addingTimeInterval(4)])
        #expect(slice.events.map(\.id) == [event.id])
        #expect(slice.diagnoses.map(\.id) == [diagnosis.id])
        #expect(slice.session.frameCount == 4)
        await recorder.close()
    }

    @Test func filteredReplayRespectsRecordedIntervalsAndSleepBoundaries() async throws {
        let files = RecorderTestFiles()
        defer { files.remove() }
        let recorder = try FlightRecorder(url: files.database)
        let session = try await recorder.start(name: "Variable sampling", at: epoch)
        let reading = HistoryFrame.Reading(id: "cpu", name: "CPU", unit: "%", value: 0)
        let frames = [
            HistoryFrame(time: epoch, readings: [reading]),
            HistoryFrame(time: epoch.addingTimeInterval(60), readings: [reading], expectedInterval: 60),
            HistoryFrame(time: epoch.addingTimeInterval(70), readings: [reading], expectedInterval: 2)
        ]
        for frame in frames {
            try await recorder.append(sessionID: session.id, frame: frame, events: [], diagnoses: [])
        }
        let saved = try await recorder.load(sessionID: session.id)
        await recorder.close()
        let replay = HistorySelection(metricID: "cpu").filter(saved).frames
        try #require(replay.count == 3)
        #expect(replay[0].expectedInterval == nil)
        #expect(replay[0].continuesSeries(after: epoch.addingTimeInterval(-6), boundaries: []))
        #expect(!replay[0].continuesSeries(after: epoch.addingTimeInterval(-7), boundaries: []))
        #expect(replay[1].continuesSeries(after: epoch, boundaries: []))
        #expect(!replay[1].continuesSeries(after: epoch, boundaries: [epoch.addingTimeInterval(1)]))
        #expect(!replay[2].continuesSeries(after: replay[1].time, boundaries: []))
    }

    @Test func markersSurviveFinishAndDeletionIsSessionScoped() async throws {
        let files = RecorderTestFiles()
        defer { files.remove() }
        let recorder = try FlightRecorder(url: files.database)
        let first = try await recorder.start(name: "First", at: epoch)
        let second = try await recorder.start(name: "Second", at: epoch.addingTimeInterval(1))
        try await recorder.append(sessionID: first.id, frame: .init(time: epoch), events: [], diagnoses: [])
        try await recorder.finish(sessionID: first.id, at: epoch.addingTimeInterval(2))
        try await recorder.mark(sessionID: first.id, name: "Dock unplugged", at: epoch)
        let history = try await recorder.load(sessionID: first.id)
        #expect(history.events.first?.kind == "marker")
        #expect(history.events.first?.title == "Dock unplugged")
        #expect(history.session.frameCount == 1)
        do {
            try await recorder.append(sessionID: first.id, frame: .init(time: epoch), events: [], diagnoses: [])
            Issue.record("An ended session accepted a sample.")
        } catch FlightRecorderError.sessionFinished {}
        try await recorder.delete(sessionID: first.id)
        #expect(try await recorder.sessions().map(\.id) == [second.id])
        do {
            _ = try await recorder.load(sessionID: first.id)
            Issue.record("Deleted history remains queryable.")
        } catch FlightRecorderError.sessionNotFound {}
        await recorder.close()
    }

    @Test func appendRollsBackFrameAndMetadataWhenAnEventFails() async throws {
        let files = RecorderTestFiles()
        defer { files.remove() }
        let recorder = try FlightRecorder(url: files.database)
        let session = try await recorder.start(name: "Atomic", at: epoch)
        let invalid = DiagnosticEvent(time: Date(timeIntervalSince1970: .infinity), kind: "invalid", title: "Invalid", detail: "")
        do {
            try await recorder.append(sessionID: session.id, frame: .init(time: epoch), events: [invalid], diagnoses: [])
            Issue.record("An invalid event was accepted.")
        } catch FlightRecorderError.invalidDate {}
        let slice = try await recorder.load(sessionID: session.id)
        #expect(slice.frames.isEmpty)
        #expect(slice.events.isEmpty)
        #expect(slice.session.frameCount == 0)
        #expect(slice.session.lastSampleAt == nil)
        await recorder.close()
    }

    @Test func paginationKeepsEveryRecordAtTheSameTimestamp() async throws {
        let files = RecorderTestFiles()
        defer { files.remove() }
        let recorder = try FlightRecorder(url: files.database)
        let session = try await recorder.start(name: "Pages", at: epoch)
        let events = (0..<11).map {
            DiagnosticEvent(time: epoch, kind: "marker", title: "Marker \($0)", detail: "")
        }
        try await recorder.append(sessionID: session.id, frame: .init(time: epoch), events: events, diagnoses: [])
        var cursor: RecordingCursor?
        var identifiers: [UUID] = []
        var frameCount = 0
        repeat {
            let page = try await recorder.page(sessionID: session.id, from: epoch, through: epoch, after: cursor, limit: 3)
            identifiers += page.slice.events.map(\.id)
            frameCount += page.slice.frames.count
            cursor = page.nextCursor
        } while cursor != nil
        #expect(identifiers == events.map(\.id))
        #expect(frameCount == 1)
        await recorder.close()
    }

    @Test func oversizedSelectionThrowsAndPagesExportTheWholeSession() async throws {
        let files = RecorderTestFiles()
        defer { files.remove() }
        let recorder = try FlightRecorder(url: files.database)
        let session = try await recorder.start(name: "Long recording", at: epoch)
        let events = (0...FlightRecorder.maximumQueryRecords).map {
            DiagnosticEvent(time: epoch.addingTimeInterval(Double($0)), kind: "marker", title: "Marker \($0)", detail: "")
        }
        try await recorder.append(sessionID: session.id, frame: nil, events: events, diagnoses: [])
        do {
            _ = try await recorder.load(sessionID: session.id)
            Issue.record("A large selection returned silently truncated history.")
        } catch FlightRecorderError.queryLimitExceeded(let limit) {
            #expect(limit == FlightRecorder.maximumQueryRecords)
        }
        var cursor: RecordingCursor?
        var count = 0
        repeat {
            let page = try await recorder.page(sessionID: session.id, after: cursor, limit: 1_000)
            count += page.slice.events.count
            cursor = page.nextCursor
        } while cursor != nil
        #expect(count == events.count)
        await recorder.close()
    }
}

private struct RecorderTestFiles {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MakkuroScope-RecorderTests-\(UUID().uuidString)", isDirectory: true)
    var database: URL { directory.appendingPathComponent("history.sqlite3") }
    func remove() { try? FileManager.default.removeItem(at: directory) }
}
