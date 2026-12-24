// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import GriefSeed

public struct HistorySelection: Sendable, Codable, Equatable {
    public var from: Date?
    public var through: Date?
    public var portID: String?
    public var deviceID: String?
    public var metricID: String?

    public init(from: Date? = nil, through: Date? = nil, portID: String? = nil, deviceID: String? = nil, metricID: String? = nil) {
        self.from = from
        self.through = through
        self.portID = portID
        self.deviceID = deviceID
        self.metricID = metricID
    }

    private func accepts(_ time: Date) -> Bool {
        if let from, time < from { return false }
        if let through, time > through { return false }
        return true
    }

    public func matches(_ item: DiagnosticEvent) -> Bool {
        accepts(item.time)
            && (portID == nil || portID == item.portID)
            && (deviceID == nil || deviceID == item.deviceID)
            && (metricID == nil || metricID == item.metricID)
    }

    public func matches(_ item: Diagnosis) -> Bool {
        accepts(item.time) && (portID == nil || portID == item.portID) && (deviceID == nil || deviceID == item.deviceID)
            && (metricID == nil || metricID == item.metricID)
    }

    public func matches(_ reading: HistoryFrame.Reading) -> Bool {
        // Global readings stay on the timeline as context for a selected port or device.
        (metricID == nil || reading.id == metricID)
            && (portID == nil || reading.portID == nil || portID == reading.portID)
            && (deviceID == nil || reading.deviceID == nil || deviceID == reading.deviceID)
    }

    public func filter(_ slice: RecordingSlice) -> RecordingSlice {
        let frames = slice.frames.compactMap { frame -> HistoryFrame? in
            guard accepts(frame.time) else { return nil }
            let devices = frame.devices?.filter { (deviceID == nil || deviceID == $0.id) && (portID == nil || portID == $0.portID) }
            let ports = frame.ports?.filter { candidate in
                (portID == nil || portID == candidate.id) &&
                (deviceID == nil || devices?.contains(where: { $0.portID == candidate.id }) == true)
            }
            if portID != nil && ports?.isEmpty != false { return nil }
            if deviceID != nil && devices?.isEmpty != false { return nil }
            let readings = frame.readings.filter { item in
                matches(item) && (deviceID == nil || item.portID == nil || devices?.first?.portID == item.portID)
            }
            return HistoryFrame(time: frame.time, thermalState: frame.thermalState,
                                memoryPressure: frame.memoryPressure, powerSource: frame.powerSource,
                                charging: frame.charging, ports: ports, devices: devices, readings: readings,
                                expectedInterval: frame.expectedInterval)
        }
        let events = slice.events.filter { matches($0) }
        let diagnoses = slice.diagnoses.filter { matches($0) }
        return RecordingSlice(session: slice.session, frames: frames, events: events, diagnoses: diagnoses)
    }
}

/// Compare complete observations, without substituting a zero when a reading disappears.
public struct FrameChange: Identifiable, Sendable {
    public let name: String
    public let before: String?
    public let after: String?
    public var id: String { name }

    public static func between(_ left: HistoryFrame, _ right: HistoryFrame) -> [Self] {
        let a = left.state(), b = right.state()
        return Set(a.keys).union(b.keys).sorted().compactMap { key in
            guard a[key] != b[key] else { return nil }
            return Self(name: key, before: a[key], after: b[key])
        }
    }
}
