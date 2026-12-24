// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import Sibyl

public struct InterfaceSnapshotSummary: Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let capturedAt: Date
    public let context: InterfaceContext
    public let fieldCount: Int
}

/// Files are created only after an explicit save or import. Reads never initiate hardware collection.
public actor RebellionStore {
    public let directory: URL
    public init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MakkuroScope/Interfaces", isDirectory: true)
    }
    public func list() throws -> [InterfaceSnapshotSummary] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        var result: [InterfaceSnapshotSummary] = []
        for file in files where file.pathExtension == "json" && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let snapshot = try InterfaceSnapshot.decode(boundedData(file, limit: 16_000_000))
            result.append(.init(id: snapshot.id, title: snapshot.title, capturedAt: snapshot.capturedAt,
                                context: snapshot.context, fieldCount: snapshot.fields.count))
        }
        return result.sorted { $0.capturedAt > $1.capturedAt }
    }
    public func save(_ snapshot: InterfaceSnapshot) throws {
        let data = try snapshot.jsonData()
        try prepare()
        try data.write(to: url(snapshot.id), options: .atomic)
    }
    public func load(_ id: UUID) throws -> InterfaceSnapshot {
        let snapshot = try InterfaceSnapshot.decode(boundedData(url(id), limit: 16_000_000))
        guard snapshot.id == id else { throw InterfaceError.invalid("Snapshot document identifier does not match the stored file.") }
        return snapshot
    }
    public func delete(_ id: UUID) throws { try FileManager.default.removeItem(at: url(id)) }
    @discardableResult public func importSnapshot(_ data: Data) throws -> InterfaceSnapshot {
        let snapshot = try InterfaceSnapshot.decode(data)
        try save(snapshot); return snapshot
    }
    public func exportSnapshot(_ id: UUID) throws -> Data { try load(id).jsonData() }
    // Kept outside both the capture and compatibility export pipelines.
    private var meaningsURL: URL { directory.appendingPathComponent("field-meanings.json") }
    public func meanings() throws -> [FieldSchema: FieldMeaning] {
        guard FileManager.default.fileExists(atPath: meaningsURL.path) else { return [:] }
        return try JSONDecoder().decode([FieldSchema: FieldMeaning].self, from: boundedData(meaningsURL, limit: 8_000_000))
    }
    @discardableResult
    public func setMeaning(_ meaning: FieldMeaning?, for schema: FieldSchema) throws -> [FieldSchema: FieldMeaning] {
        var records = try meanings()
        records[schema] = meaning
        let data = try JSONEncoder().encode(records)
        guard data.count <= 8_000_000 else { throw InterfaceError.invalid("The local meaning library is full.") }
        try prepare()
        try data.write(to: meaningsURL, options: .atomic)
        return records
    }
    public func compatibility() throws -> [CompatibilityRecord] {
        let file = directory.appendingPathComponent("compatibility.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try CompatibilityReport.decode(boundedData(file, limit: 8_000_000))
    }
    public func upsert(_ record: CompatibilityRecord) throws {
        try record.validate()
        var records = try compatibility()
        records.removeAll { $0.id == record.id }
        records.append(record)
        try saveCompatibility(records)
    }
    public func deleteCompatibility(_ id: UUID) throws {
        var records = try compatibility()
        records.removeAll { $0.id == id }
        try saveCompatibility(records)
    }
    @discardableResult public func importCompatibility(_ data: Data) throws -> Int {
        let imported = try CompatibilityReport.decode(data)
        var rows = try compatibility()
        let ids = Set(imported.map(\.id))
        rows.removeAll { ids.contains($0.id) }
        rows += imported
        try saveCompatibility(rows)
        return imported.count
    }
    public func exportCompatibility(format: RebellionFormat) throws -> Data {
        try CompatibilityReport.export(compatibility(), format: format)
    }
    private func saveCompatibility(_ records: [CompatibilityRecord]) throws {
        guard records.count <= 20_000 else { throw InterfaceError.invalid("The compatibility library is full.") }
        let data = try CompatibilityReport.export(records, format: .json)
        try prepare()
        try data.write(to: directory.appendingPathComponent("compatibility.json"), options: .atomic)
    }
    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
    private func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }
    private func boundedData(_ url: URL, limit: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true, let count = values.fileSize, count <= limit else {
            throw InterfaceError.invalid("The selected document is oversized or is a symbolic link.")
        }
        return try Data(contentsOf: url)
    }
}
