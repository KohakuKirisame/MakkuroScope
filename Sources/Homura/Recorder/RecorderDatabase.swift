// SPDX-License-Identifier: AGPL-3.0-only

import Darwin
import Foundation
import SQLite3

/// Used only by FlightRecorder's actor. Statements never escape the actor's synchronous work.
final class RecorderDatabase {
    private let lifetime: RecorderDatabaseHandle
    var handle: OpaquePointer { lifetime.handle }
    let readOnly: Bool

    init(url: URL, readOnly: Bool, create: Bool) throws {
        self.readOnly = readOnly
        if create {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            // O_EXCL preserves an existing database if another process starts simultaneously.
            let descriptor = url.path.withCString { Darwin.open($0, O_CREAT | O_EXCL | O_RDWR, 0o600) }
            if descriptor >= 0 { Darwin.close(descriptor) }
            else if errno != EEXIST { throw FlightRecorderError.storage(String(cString: strerror(errno))) }
        }
        if !readOnly {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        var database: OpaquePointer?
        let flags = (readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE) | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(url.path, &database, flags, nil)
        guard result == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open database."
            if let database { sqlite3_close_v2(database) }
            throw FlightRecorderError.storage(message)
        }
        lifetime = RecorderDatabaseHandle(database)
        sqlite3_busy_timeout(handle, 5_000)
        try execute("PRAGMA foreign_keys = ON")
        let schema: Int32 = try {
            let version = try statement("PRAGMA user_version")
            guard try version.step() else { throw FlightRecorderError.corruptRecord }
            return Int32(version.integer(0))
        }()
        guard schema == 1 || (schema == 0 && create) else {
            throw FlightRecorderError.unsupportedSchema(schema)
        }
        if !readOnly {
            try execute("PRAGMA journal_mode = WAL")
            try execute("PRAGMA synchronous = FULL")
            if schema == 0 { try createSchema() }
        }
    }

    func statement(_ sql: String, _ values: [RecorderValue] = []) throws -> RecorderStatement {
        try RecorderStatement(database: handle, sql: sql, values: values)
    }

    func execute(_ sql: String, _ values: [RecorderValue] = []) throws {
        let query = try statement(sql, values)
        while try query.step() {}
    }

    func transaction<T>(write: Bool, _ operation: () throws -> T) throws -> T {
        try execute(write ? "BEGIN IMMEDIATE" : "BEGIN DEFERRED")
        do {
            let result = try operation()
            try execute("COMMIT")
            return result
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func createSchema() throws {
        try transaction(write: true) {
            try execute("""
                CREATE TABLE IF NOT EXISTS recording_sessions (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    started_at REAL NOT NULL,
                    ended_at REAL,
                    last_sample_at REAL,
                    frame_count INTEGER NOT NULL DEFAULT 0
                )
                """)
            // Version 1 payloads are exclusively LZFSE-compressed JSON.
            try execute("""
                CREATE TABLE IF NOT EXISTS recording_records (
                    sequence INTEGER PRIMARY KEY AUTOINCREMENT,
                    session_id TEXT NOT NULL REFERENCES recording_sessions(id) ON DELETE CASCADE,
                    time REAL NOT NULL,
                    kind INTEGER NOT NULL CHECK (kind BETWEEN 0 AND 2),
                    record_id TEXT,
                    payload BLOB NOT NULL
                )
                """)
            try execute("""
                CREATE TABLE IF NOT EXISTS recording_dimensions (
                    session_id TEXT NOT NULL REFERENCES recording_sessions(id) ON DELETE CASCADE,
                    category TEXT NOT NULL,
                    key TEXT NOT NULL,
                    name TEXT NOT NULL,
                    PRIMARY KEY (session_id, category, key)
                ) WITHOUT ROWID
                """)
            try execute("CREATE INDEX IF NOT EXISTS recording_time ON recording_records(session_id, time, sequence)")
            try execute("CREATE UNIQUE INDEX IF NOT EXISTS recording_identity ON recording_records(session_id, kind, record_id)")
            try execute("CREATE INDEX IF NOT EXISTS recording_start ON recording_sessions(started_at DESC)")
            try execute("PRAGMA user_version = 1")
        }
    }
}

private final class RecorderDatabaseHandle {
    let handle: OpaquePointer
    init(_ handle: OpaquePointer) { self.handle = handle }
    deinit { sqlite3_close_v2(handle) }
}

enum RecorderValue {
    case text(String), number(Double), integer(Int64), blob(Data), null
}

final class RecorderStatement {
    private let database: OpaquePointer
    private let lifetime: RecorderStatementHandle
    private var handle: OpaquePointer { lifetime.handle }

    init(database: OpaquePointer, sql: String, values: [RecorderValue]) throws {
        self.database = database
        var prepared: OpaquePointer?
        let result = sqlite3_prepare_v2(database, sql, -1, &prepared, nil)
        guard result == SQLITE_OK, let prepared else {
            if let prepared { sqlite3_finalize(prepared) }
            throw FlightRecorderError.storage(String(cString: sqlite3_errmsg(database)))
        }
        lifetime = RecorderStatementHandle(prepared)
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let status: Int32
            switch value {
            case .text(let string):
                status = string.withCString { sqlite3_bind_text(prepared, index, $0, -1, transient) }
            case .number(let number): status = sqlite3_bind_double(prepared, index, number)
            case .integer(let integer): status = sqlite3_bind_int64(prepared, index, integer)
            case .blob(let data):
                status = data.withUnsafeBytes { sqlite3_bind_blob64(prepared, index, $0.baseAddress, UInt64($0.count), transient) }
            case .null: status = sqlite3_bind_null(prepared, index)
            }
            guard status == SQLITE_OK else {
                throw FlightRecorderError.storage(String(cString: sqlite3_errmsg(database)))
            }
        }
    }

    func step() throws -> Bool {
        switch sqlite3_step(handle) {
        case SQLITE_ROW: true
        case SQLITE_DONE: false
        default: throw FlightRecorderError.storage(String(cString: sqlite3_errmsg(database)))
        }
    }

    func string(_ column: Int32) throws -> String {
        guard let value = sqlite3_column_text(handle, column) else { throw FlightRecorderError.corruptRecord }
        return String(cString: value)
    }

    func number(_ column: Int32) -> Double { sqlite3_column_double(handle, column) }
    func integer(_ column: Int32) -> Int64 { sqlite3_column_int64(handle, column) }
    func isNull(_ column: Int32) -> Bool { sqlite3_column_type(handle, column) == SQLITE_NULL }

    func data(_ column: Int32) throws -> Data {
        guard let bytes = sqlite3_column_blob(handle, column) else { throw FlightRecorderError.corruptRecord }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(handle, column)))
    }
}

private final class RecorderStatementHandle {
    let handle: OpaquePointer
    init(_ handle: OpaquePointer) { self.handle = handle }
    deinit { sqlite3_finalize(handle) }
}
