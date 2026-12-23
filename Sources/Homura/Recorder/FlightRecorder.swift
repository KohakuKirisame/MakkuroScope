// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import GriefSeed
import ScopeCore

/// Local, opt-in history. Construction and queries never create a database or start a session.
public actor FlightRecorder {
    public static let defaultURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MakkuroScope", isDirectory: true)
        .appendingPathComponent("FlightRecorder.sqlite3")
    public static let maximumQueryRecords = 10_000

    private let url: URL
    private let readOnly: Bool
    private var database: RecorderDatabase?
    private struct Dimension: Hashable {
        let category: String
        let key: String
        let name: String
        init(_ category: String, _ key: String, _ name: String) {
            self.category = category
            self.key = key
            self.name = name
        }
    }
    private var catalogID: UUID?
    private var indexed: Set<Dimension> = []
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(url: URL = FlightRecorder.defaultURL, readOnly: Bool = false) throws {
        guard url.isFileURL, !url.hasDirectoryPath else { throw FlightRecorderError.invalidURL }
        self.url = url
        self.readOnly = readOnly
    }

    public func start(name: String, at time: Date) throws -> RecordingSession {
        try requireWritable()
        let label = try validName(name)
        try validate(time)
        let store = try open(write: true, create: true)
        guard let store else { throw FlightRecorderError.storage("Could not create database.") }
        let session = RecordingSession(id: UUID(), name: label, startedAt: time, endedAt: nil, lastSampleAt: nil, frameCount: 0, context: .current)
        let context = String(decoding: try encoder.encode(MachineContext.current), as: UTF8.self)
        try store.transaction(write: true) {
            try store.execute("INSERT INTO recording_sessions(id, name, started_at) VALUES (?, ?, ?)", [
                .text(session.id.uuidString), .text(label), .number(time.timeIntervalSince1970),
            ])
            try store.execute("INSERT INTO recording_dimensions(session_id, category, key, name) VALUES (?, 'origin', 'machine', ?)",
                              [.text(session.id.uuidString), .text(context)])
        }
        return session
    }

    public func finish(sessionID: UUID, at time: Date) throws {
        try requireWritable()
        try validate(time)
        let store = try existingStore(sessionID, write: true)
        try store.transaction(write: true) {
            let session = try session(sessionID, in: store)
            guard session.endedAt == nil else { return }
            guard time >= session.startedAt, session.lastSampleAt.map({ time >= $0 }) ?? true else {
                throw FlightRecorderError.invalidRange
            }
            try store.execute("UPDATE recording_sessions SET ended_at = ? WHERE id = ?", [
                .number(time.timeIntervalSince1970), .text(sessionID.uuidString),
            ])
        }
    }

    public func append(sessionID: UUID, frame: HistoryFrame?, events: [DiagnosticEvent], diagnoses: [Diagnosis]) throws {
        try requireWritable()
        let store = try existingStore(sessionID, write: true)
        if catalogID != sessionID { indexed.removeAll(); catalogID = sessionID }
        var additions: Set<Dimension> = []
        if let frame {
            for port in frame.ports ?? [] { additions.insert(Dimension("port", port.id, port.id)) }
            for device in frame.devices ?? [] {
                let name = device.name + (device.portID.map { " · " + $0 } ?? "")
                additions.insert(Dimension("device", device.id, name))
            }
            for value in frame.readings {
                additions.insert(Dimension("metric", value.id, value.name + " (" + value.unit + ")"))
            }
        }
        additions.subtract(indexed)
        try store.transaction(write: true) {
            let recording = try session(sessionID, in: store)
            guard recording.endedAt == nil else { throw FlightRecorderError.sessionFinished(sessionID) }
            if let frame {
                try insert(frame, at: frame.time, kind: 0, id: nil, sessionID: sessionID, in: store)
                try store.execute("""
                    UPDATE recording_sessions
                    SET frame_count = frame_count + 1,
                        last_sample_at = CASE WHEN last_sample_at IS NULL OR last_sample_at < ? THEN ? ELSE last_sample_at END
                    WHERE id = ?
                    """, [.number(frame.time.timeIntervalSince1970), .number(frame.time.timeIntervalSince1970), .text(sessionID.uuidString)])
            }
            for event in events {
                try insert(event, at: event.time, kind: 1, id: event.id, sessionID: sessionID, in: store)
            }
            for diagnosis in diagnoses {
                try insert(diagnosis, at: diagnosis.time, kind: 2, id: diagnosis.id, sessionID: sessionID, in: store)
            }
            for item in additions {
                try store.execute("""
                    INSERT INTO recording_dimensions(session_id, category, key, name) VALUES (?, ?, ?, ?)
                    ON CONFLICT(session_id, category, key) DO UPDATE SET name = excluded.name
                    """, [.text(sessionID.uuidString), .text(item.category), .text(item.key), .text(item.name)])
            }
        }
        indexed.formUnion(additions)
    }

    public func catalog(sessionID: UUID) throws -> RecordingCatalog {
        let store = try existingStore(sessionID, write: false)
        _ = try session(sessionID, in: store)
        let query = try store.statement("SELECT category, key, name FROM recording_dimensions WHERE session_id = ? ORDER BY key",
                                        [.text(sessionID.uuidString)])
        var catalog = RecordingCatalog()
        while try query.step() {
            let key = try query.string(1)
            switch try query.string(0) {
            case "origin": break
            case "port": catalog.ports.append(key)
            case "device": catalog.devices[key] = try query.string(2)
            case "metric": catalog.metrics[key] = try query.string(2)
            default: throw FlightRecorderError.corruptRecord
            }
        }
        return catalog
    }

    /// Markers may be added to an ended session when reviewing an earlier moment.
    public func mark(sessionID: UUID, name: String, at time: Date) throws {
        try requireWritable()
        let label = try validName(name)
        try validate(time)
        let store = try existingStore(sessionID, write: true)
        try store.transaction(write: true) {
            _ = try session(sessionID, in: store)
            let event = DiagnosticEvent(id: UUID(), time: time, kind: "marker", title: label, detail: "",
                                        portID: nil, deviceID: nil, metricID: nil)
            try insert(event, at: time, kind: 1, id: event.id, sessionID: sessionID, in: store)
        }
    }

    /// Lists metadata only, newest first. An absent database has no sessions.
    public func sessions() throws -> [RecordingSession] {
        guard let store = try open(write: false) else { return [] }
        let query = try store.statement("SELECT id, name, started_at, ended_at, last_sample_at, frame_count, (SELECT name FROM recording_dimensions WHERE session_id=recording_sessions.id AND category='origin' AND key='machine') FROM recording_sessions ORDER BY started_at DESC, id")
        var result: [RecordingSession] = []
        while try query.step() { result.append(try decodeSession(query)) }
        return result
    }

    /// Both time boundaries are inclusive. Large selections throw without returning partial history.
    public func load(sessionID: UUID, from: Date? = nil, through: Date? = nil) throws -> RecordingSlice {
        let result = try page(sessionID: sessionID, from: from, through: through, limit: Self.maximumQueryRecords)
        guard result.nextCursor == nil else { throw FlightRecorderError.queryLimitExceeded(Self.maximumQueryRecords) }
        return result.slice
    }

    /// Keyset pagination preserves rows sharing a timestamp. Each page uses one consistent read transaction.
    /// For an export of an active session, use a fixed `through` time for every page.
    public func page(sessionID: UUID, from: Date? = nil, through: Date? = nil,
                     after: RecordingCursor? = nil, limit: Int = 1_000, findingsOnly: Bool = false) throws -> RecordingPage {
        guard (1...Self.maximumQueryRecords).contains(limit) else { throw FlightRecorderError.invalidPageSize }
        if let from { try validate(from) }
        if let through { try validate(through) }
        if let from, let through, from > through { throw FlightRecorderError.invalidRange }
        if let after { try validate(after.time) }
        let store = try existingStore(sessionID, write: false)
        return try store.transaction(write: false) {
            let recording = try session(sessionID, in: store)
            var conditions = ["session_id = ?"]
            if findingsOnly { conditions.append("kind = 2") }
            var values: [RecorderValue] = [.text(sessionID.uuidString)]
            if let from {
                conditions.append("time >= ?")
                values.append(.number(from.timeIntervalSince1970))
            }
            if let through {
                conditions.append("time <= ?")
                values.append(.number(through.timeIntervalSince1970))
            }
            if let after {
                conditions.append("(time > ? OR (time = ? AND sequence > ?))")
                values += [.number(after.time.timeIntervalSince1970), .number(after.time.timeIntervalSince1970), .integer(after.sequence)]
            }
            values.append(.integer(Int64(limit + 1)))
            let query = try store.statement("SELECT sequence, time, kind, payload FROM recording_records WHERE \(conditions.joined(separator: " AND ")) ORDER BY time, sequence LIMIT ?", values)
            var frames: [HistoryFrame] = []
            var events: [DiagnosticEvent] = []
            var diagnoses: [Diagnosis] = []
            var cursor: RecordingCursor?
            var count = 0
            var more = false
            while try query.step() {
                if count == limit { more = true; break }
                let data = try (query.data(3) as NSData).decompressed(using: .lzfse) as Data
                switch query.integer(2) {
                case 0: frames.append(try decoder.decode(HistoryFrame.self, from: data))
                case 1: events.append(try decoder.decode(DiagnosticEvent.self, from: data))
                case 2: diagnoses.append(try decoder.decode(Diagnosis.self, from: data))
                default: throw FlightRecorderError.corruptRecord
                }
                cursor = RecordingCursor(time: Date(timeIntervalSince1970: query.number(1)), sequence: query.integer(0))
                count += 1
            }
            return RecordingPage(slice: RecordingSlice(session: recording, frames: frames, events: events, diagnoses: diagnoses),
                                 nextCursor: more ? cursor : nil)
        }
    }

    public func delete(sessionID: UUID) throws {
        try requireWritable()
        let store = try existingStore(sessionID, write: true)
        try store.transaction(write: true) {
            _ = try session(sessionID, in: store)
            try store.execute("DELETE FROM recording_sessions WHERE id = ?", [.text(sessionID.uuidString)])
        }
    }

    /// Releases the SQLite connection without changing session state.
    public func close() { database = nil }

    private func open(write: Bool, create: Bool = false) throws -> RecorderDatabase? {
        if write { try requireWritable() }
        if let database, !write || !database.readOnly { return database }
        guard create || FileManager.default.fileExists(atPath: url.path) else { return nil }
        database = nil
        let store = try RecorderDatabase(url: url, readOnly: !write, create: create)
        database = store
        return store
    }

    private func existingStore(_ sessionID: UUID, write: Bool) throws -> RecorderDatabase {
        guard let store = try open(write: write) else { throw FlightRecorderError.sessionNotFound(sessionID) }
        return store
    }

    private func session(_ id: UUID, in store: RecorderDatabase) throws -> RecordingSession {
        let query = try store.statement("SELECT id, name, started_at, ended_at, last_sample_at, frame_count, (SELECT name FROM recording_dimensions WHERE session_id=recording_sessions.id AND category='origin' AND key='machine') FROM recording_sessions WHERE id = ?", [.text(id.uuidString)])
        guard try query.step() else { throw FlightRecorderError.sessionNotFound(id) }
        return try decodeSession(query)
    }

    private func decodeSession(_ query: RecorderStatement) throws -> RecordingSession {
        guard let id = UUID(uuidString: try query.string(0)) else { throw FlightRecorderError.corruptRecord }
        return RecordingSession(id: id, name: try query.string(1), startedAt: Date(timeIntervalSince1970: query.number(2)),
                                endedAt: query.isNull(3) ? nil : Date(timeIntervalSince1970: query.number(3)),
                                lastSampleAt: query.isNull(4) ? nil : Date(timeIntervalSince1970: query.number(4)),
                                frameCount: Int(query.integer(5)),
                                context: query.isNull(6) ? nil : try decoder.decode(MachineContext.self, from: Data(query.string(6).utf8)))
    }

    private func insert<T: Encodable>(_ value: T, at time: Date, kind: Int64, id: UUID?, sessionID: UUID, in store: RecorderDatabase) throws {
        try validate(time)
        let payload = try (encoder.encode(value) as NSData).compressed(using: .lzfse) as Data
        try store.execute("""
            INSERT INTO recording_records(session_id, time, kind, record_id, payload) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(session_id, kind, record_id) DO NOTHING
            """, [.text(sessionID.uuidString), .number(time.timeIntervalSince1970), .integer(kind),
                   id.map { .text($0.uuidString) } ?? .null, .blob(payload)])
    }

    private func requireWritable() throws {
        guard !readOnly else { throw FlightRecorderError.readOnly }
    }

    private func validName(_ name: String) throws -> String {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { throw FlightRecorderError.invalidName }
        return label
    }

    private func validate(_ time: Date) throws {
        guard time.timeIntervalSince1970.isFinite else { throw FlightRecorderError.invalidDate }
    }
}
