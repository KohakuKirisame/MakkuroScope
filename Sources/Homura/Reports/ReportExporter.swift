// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import CoreFoundation
import ScopeCore
import GriefSeed

public enum ReportFormat: String, Sendable, CaseIterable {
    case json, csv, text

    public var suffix: String { self == .text ? "txt" : rawValue }
    public var label: String { self == .text ? "Text report" : rawValue.uppercased() }
}

/// Each format uses the same typed payload. A report never includes process rows.
public enum ReportExporter {
    private static func encoded<T: Encodable>(_ value: T, pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if pretty { encoder.outputFormatting.insert(.prettyPrinted) }
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var field = encoder.singleValueContainer()
            try field.encode(stamp(date))
        }
        return try encoder.encode(value)
    }

    private static func stamp(_ date: Date) -> String {
        date.ISO8601Format(.init(includingFractionalSeconds: true))
    }

    /// Keep arbitrary device names and user markers as literal spreadsheet strings.
    static func csv(_ fields: [String]) -> String {
        fields.map { value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let formula = trimmed.first.map { "=+-@".contains($0) } == true && Double(trimmed) == nil
            let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"" + (formula ? "'" : "") + escaped + "\""
        }.joined(separator: ",") + "\r\n"
    }

    private static func clean(_ value: String) -> String {
        value.components(separatedBy: .controlCharacters).joined(separator: " ")
    }

    private static func lines(_ value: Any, path: String, consume: (String, String) -> Void) {
        if let object = value as? [String: Any] {
            for key in object.keys.sorted() {
                if let child = object[key] { lines(child, path: path.isEmpty ? key : path + "." + key, consume: consume) }
            }
        } else if let list = value as? [Any] {
            if list.isEmpty { consume(path, "[]") }
            for (i, child) in list.enumerated() { lines(child, path: "\(path)[\(i)]", consume: consume) }
        } else if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            consume(path, number.boolValue ? "true" : "false")
        } else {
            consume(path, String(describing: value))
        }
    }

    public static func snapshot(_ snapshot: Snapshot, format: ReportFormat) throws -> Data {
        let data = try encoded(snapshot.projecting(processes: nil), pretty: format == .json)
        if format == .json { return data }
        if format == .csv {
            var output = csv(["capturedAt", "field", "value"])
            let date = stamp(snapshot.capturedAt)
            lines(try JSONSerialization.jsonObject(with: data), path: "") { path, value in
                output += csv([date, path, value])
            }
            return Data(output.utf8)
        }
        var result = ["MakkuroScope · Hardware snapshot", stamp(snapshot.capturedAt),
                      "macOS \(snapshot.macOS) · \(snapshot.logicalCPUCount) logical CPUs · \(snapshot.memoryLabel)",
                      "Thermal state  " + (snapshot.thermalState ?? "Unavailable"),
                      "Memory pressure  " + (snapshot.system.memoryPressure ?? "Unavailable"),
                      "Power source  " + (snapshot.power?.source?.rawValue ?? "Unavailable")]
        var heading = ""
        for metric in snapshot.metrics {
            if heading != metric.section { heading = metric.section; result += ["", heading] }
            result.append("  \(metric.name)  \(metric.text)")
        }
        let sections = (snapshot.ports ?? []).flatMap { port in
            port.detailSections.map { (port.id + " · " + $0.title, $0.rows) }
        } + ((snapshot.power?.detailSections ?? []) + snapshot.displays.sections).map { ($0.title, $0.rows) }
        for (name, rows) in sections {
            result += ["", name]
            for field in rows { result.append("  \(field.label)  \(field.value ?? "Unavailable")") }
        }
        result += ["", "USB topology"]
        result += snapshot.topology?.textReport.components(separatedBy: "\n") ?? ["Unavailable"]
        return Data((result.map(clean).joined(separator: "\n") + "\n").utf8)
    }

    public static func sessions(_ sessions: [RecordingSession], format: ReportFormat) throws -> Data {
        if format == .json { return try encoded(sessions, pretty: true) }
        var result = format == .csv ? csv(["id", "name", "startedAt", "endedAt", "lastSampleAt", "frames"]) : "MakkuroScope · Recorded sessions\n"
        for session in sessions {
            let fields = [session.id.uuidString, session.name, stamp(session.startedAt),
                          session.endedAt.map(stamp) ?? "", session.lastSampleAt.map(stamp) ?? "", String(session.frameCount)]
            if format == .csv { result += csv(fields) }
            else { result += "\(fields[0])  \(clean(session.name)) · \(fields[2]) · \(session.frameCount) frames\n" }
        }
        return Data(result.utf8)
    }

    private static func summary(_ diagnosis: Diagnosis) -> String {
        var lines = ["\(stamp(diagnosis.time))  \(diagnosis.title) · \(diagnosis.confidence)",
                     "  Possible cause  " + diagnosis.cause]
        if let port = diagnosis.portID { lines.append("  Port  " + port) }
        if let device = diagnosis.deviceID { lines.append("  Device  " + device) }
        lines += diagnosis.evidence.map { "  • " + $0 }
        lines.append("  Next step  " + diagnosis.advice)
        return lines.map(clean).joined(separator: "\n") + "\n"
    }

    private static let columns = ["time", "category", "title", "port", "device", "metric", "possibleCause",
                                  "confidence", "evidence", "advice", "eventIDs"]

    private static func findingCSV(_ item: Diagnosis) -> String {
        csv([stamp(item.time), item.category, item.title, item.portID ?? "", item.deviceID ?? "",
             item.metricID ?? "", item.cause, item.confidence, item.evidence.joined(separator: " | "),
             item.advice, item.eventIDs.map(\.uuidString).joined(separator: " ")])
    }

    public static func diagnoses(_ items: [Diagnosis], format: ReportFormat) throws -> Data {
        if format == .json { return try encoded(items, pretty: true) }
        var output = format == .csv ? csv(columns)
            : "MakkuroScope · Diagnostic findings (\(items.count))\nCandidate explanations based on observations.\n\n"
        for item in items { output += format == .csv ? findingCSV(item) : summary(item) + "\n" }
        return Data(output.utf8)
    }

    public static func recordedFindings(_ id: UUID, store: FlightRecorder, selection: HistorySelection = .init(),
                                        format: ReportFormat, write: @Sendable (Data) throws -> Void) async throws {
        var cursor: RecordingCursor?
        let through = selection.through ?? .now
        var first = true
        repeat {
            try Task.checkCancellation()
            let page = try await store.page(sessionID: id, from: selection.from, through: through,
                                            after: cursor, limit: 256, findingsOnly: true)
            var buffer = Data()
            if cursor == nil {
                let header = switch format {
                case .csv: csv(columns)
                case .json: "["
                case .text: "MakkuroScope · Diagnostic findings\nCandidate explanations based on observations.\n\n"
                }
                buffer.append(contentsOf: header.utf8)
            }
            for item in page.slice.diagnoses where selection.matches(item) {
                switch format {
                case .csv: buffer.append(contentsOf: findingCSV(item).utf8)
                case .text: buffer.append(contentsOf: (summary(item) + "\n").utf8)
                case .json:
                    if !first { buffer.append(44) }
                    buffer.append(try encoded(item))
                }
                first = false
            }
            cursor = page.nextCursor
            if cursor == nil && format == .json { buffer.append(contentsOf: "]\n".utf8) }
            if cursor == nil && first && format == .text { buffer.append(contentsOf: "No matching findings.\n".utf8) }
            if !buffer.isEmpty { try write(buffer) }
        } while cursor != nil
    }

    /// Bound memory while exporting long sessions. JSON records retain full metadata and evidence.
    public static func session(_ id: UUID, store: FlightRecorder, selection: HistorySelection = .init(),
                               format: ReportFormat, write: @Sendable (Data) throws -> Void) async throws {
        let through = selection.through ?? Date()
        var cursor: RecordingCursor?
        var started = false, firstRecord = true
        func put(_ string: String) throws { try write(Data(string.utf8)) }
        repeat {
            try Task.checkCancellation()
            let page = try await store.page(sessionID: id, from: selection.from, through: through,
                                            after: cursor, limit: 256)
            let slice = selection.filter(page.slice)
            if !started {
                switch format {
                case .json:
                    try put("{\"session\":")
                    try write(encoded(slice.session))
                    try put(",\"selection\":")
                    try write(encoded(selection))
                    try put(",\"records\":[")
                case .text:
                    try put("MakkuroScope · \(clean(slice.session.name))\n\(id.uuidString) · \(stamp(slice.session.startedAt))\n\n")
                case .csv:
                    try put(csv(["session", "time", "type", "port", "device", "field", "value", "unit", "detail"]))
                }
                started = true
            }
            var buffer = Data()
            for item in HistoryItem.sorted(slice) {
                switch format {
                case .json:
                    if !firstRecord { buffer.append(44) }
                    buffer.append(try encoded(item))
                    firstRecord = false
                case .csv:
                    buffer.append(contentsOf: item.csvRows(session: id.uuidString).utf8)
                case .text:
                    buffer.append(contentsOf: item.text.utf8)
                }
            }
            if !buffer.isEmpty { try write(buffer) }
            cursor = page.nextCursor
        } while cursor != nil
        if format == .json { try put("]}\n") }
    }

    private enum HistoryItem: Encodable {
        case frame(HistoryFrame), event(DiagnosticEvent), diagnosis(Diagnosis)

        var time: Date {
            switch self {
            case .frame(let frame): frame.time
            case .event(let event): event.time
            case .diagnosis(let diagnosis): diagnosis.time
            }
        }

        static func sorted(_ slice: RecordingSlice) -> [Self] {
            let all = slice.frames.map(Self.frame) + slice.events.map(Self.event) + slice.diagnoses.map(Self.diagnosis)
            return all.sorted { $0.time < $1.time }
        }

        enum Keys: String, CodingKey { case type, data }
        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: Keys.self)
            switch self {
            case .frame(let row): try fields.encode("frame", forKey: .type); try fields.encode(row, forKey: .data)
            case .event(let row): try fields.encode("event", forKey: .type); try fields.encode(row, forKey: .data)
            case .diagnosis(let row): try fields.encode("diagnosis", forKey: .type); try fields.encode(row, forKey: .data)
            }
        }

        func csvRows(session: String) -> String {
            let base = [session, stamp(time)]
            switch self {
            case .frame(let frame):
                var rows = ""
                for (key, value) in frame.context.sorted(by: { $0.key < $1.key }) {
                    rows += csv(base + ["state", "", "", key, value, "", ""])
                }
                for reading in frame.readings {
                    rows += csv(base + ["metric", reading.portID ?? "", reading.deviceID ?? "", reading.id,
                                         String(reading.value), reading.unit, reading.name])
                }
                return rows
            case .event(let event):
                return csv(base + [event.kind, event.portID ?? "", event.deviceID ?? "", event.metricID ?? "", event.title, "", event.detail])
            case .diagnosis(let finding):
                return csv(base + ["diagnosis", finding.portID ?? "", finding.deviceID ?? "", finding.category, finding.title,
                                   finding.confidence, summary(finding)])
            }
        }

        var text: String {
            switch self {
            case .event(let event): return stamp(time) + "  " + clean(event.title + " · " + event.detail) + "\n"
            case .diagnosis(let diagnosis): return summary(diagnosis)
            case .frame(let frame):
                let fields = frame.state().sorted { $0.key < $1.key }
                return stamp(time) + "  " + fields.map { clean($0.key + " " + $0.value) }.joined(separator: " · ") + "\n"
            }
        }
    }
}
