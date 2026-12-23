// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import GriefSeed
import ScopeCore

public struct RecordingSession: Codable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let startedAt: Date
    public let endedAt: Date?
    public let lastSampleAt: Date?
    public let frameCount: Int
    public let context: MachineContext?

    public init(id: UUID, name: String, startedAt: Date, endedAt: Date?, lastSampleAt: Date?, frameCount: Int, context: MachineContext? = nil) {
        self.id = id
        self.name = name
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.lastSampleAt = lastSampleAt
        self.frameCount = frameCount
        self.context = context
    }
}

public struct RecordingSlice: Codable, Sendable {
    public let session: RecordingSession
    public let frames: [HistoryFrame]
    public let events: [DiagnosticEvent]
    public let diagnoses: [Diagnosis]

    public init(session: RecordingSession, frames: [HistoryFrame], events: [DiagnosticEvent], diagnoses: [Diagnosis]) {
        self.session = session
        self.frames = frames
        self.events = events
        self.diagnoses = diagnoses
    }
}

/// A position in chronological order. Pass the returned cursor unchanged to the next page.
public struct RecordingCursor: Codable, Sendable {
    public let time: Date
    public let sequence: Int64

    public init(time: Date, sequence: Int64) {
        self.time = time
        self.sequence = sequence
    }
}

public struct RecordingPage: Sendable {
    public let slice: RecordingSlice
    public let nextCursor: RecordingCursor?

    public init(slice: RecordingSlice, nextCursor: RecordingCursor?) {
        self.slice = slice
        self.nextCursor = nextCursor
    }
}

public enum FlightRecorderError: Error, LocalizedError, Sendable {
    case readOnly
    case invalidURL
    case invalidName
    case invalidDate
    case invalidRange
    case invalidPageSize
    case sessionNotFound(UUID)
    case sessionFinished(UUID)
    case unsupportedSchema(Int32)
    case corruptRecord
    case queryLimitExceeded(Int)
    case storage(String)

    public var errorDescription: String? {
        switch self {
        case .readOnly: "This history store is open for reading."
        case .invalidURL: "History requires a local file URL."
        case .invalidName: "Enter a name for the recording or marker."
        case .invalidDate: "The recording time is invalid."
        case .invalidRange: "The end time precedes the start time."
        case .invalidPageSize: "The history page size is outside the supported range."
        case .sessionNotFound: "The recording session was not found."
        case .sessionFinished: "This recording session has ended."
        case .unsupportedSchema(let version): "History database version \(version) is unsupported."
        case .corruptRecord: "A stored history record could not be decoded."
        case .queryLimitExceeded(let limit): "This selection contains more than \(limit) records. Select a shorter interval or use paged export."
        case .storage(let detail): "History storage failed: \(detail)"
        }
    }
}


/// Indexed across the session so the first page can filter on a later attachment.
public struct RecordingCatalog: Sendable {
    public var ports: [String] = []
    public var devices: [String: String] = [:]
    public var metrics: [String: String] = [:]
}
