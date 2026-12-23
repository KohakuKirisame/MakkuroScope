// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import Observation
import Homura
import GriefSeed

struct HistoryPoint: Identifiable {
    let id: Int
    let time: Date
    let value: Double
    let segment: Int
}

@MainActor @Observable
final class SessionBrowser {
    private(set) var raw: RecordingSlice?
    private(set) var filtered: RecordingSlice?
    private(set) var next: RecordingCursor?
    private var cursor: RecordingCursor?
    private var past: [RecordingCursor?] = []
    private(set) var loading = false
    private var generation = 0
    var playing = false
    var speed = 4.0
    var position = 0
    var port: String?
    var device: String?
    var metric: String?
    var ranged = false
    var from = Date.now.addingTimeInterval(-3600)
    var through = Date.now
    private(set) var selection = HistorySelection()
    private(set) var points: [HistoryPoint] = []
    private(set) var portOptions: [String] = []
    private(set) var deviceOptions: [String: String] = [:]
    private(set) var metricOptions: [String: String] = [:]
    private(set) var event: DiagnosticEvent?
    private(set) var before: HistoryFrame?
    private(set) var after: HistoryFrame?
    var pageNumber: Int { past.count + 1 }
    var selectedFrame: HistoryFrame? {
        guard let frames = filtered?.frames, frames.indices.contains(position) else { return nil }
        return frames[position]
    }
    var series: String? { metric ?? (metricOptions["cpu"] != nil ? "cpu" : metricOptions.keys.sorted().first) }

    func choose(_ session: RecordingSession, center: FlightCenter) async {
        playing = false
        from = session.startedAt
        through = session.endedAt ?? .now
        ranged = false
        port = nil
        device = nil
        metric = nil
        portOptions = []
        deviceOptions = [:]
        metricOptions = [:]
        raw = nil
        filtered = nil
        await load(session.id, center: center)
    }

    func clear() {
        generation += 1
        raw = nil
        filtered = nil
        playing = false
        loading = false
    }

    func load(_ sessionID: UUID, center: FlightCenter, direction: Int = 0, samePage: Bool = false) async {
        if ranged && from > through {
            center.error = "The end must follow the start."
            playing = false
            return
        }
        let desired = HistorySelection(from: ranged ? from : nil, through: ranged ? through : nil,
                                       portID: port, deviceID: device, metricID: metric)
        var newPast = past
        var target = cursor
        if direction == 1, let next {
            newPast.append(cursor)
            target = next
        } else if direction == -1, !newPast.isEmpty {
            target = newPast.removeLast()
        } else if !samePage {
            newPast = []
            target = nil
        }
        generation += 1
        let request = generation
        loading = true
        center.error = nil
        defer { if generation == request { loading = false } }
        do {
            let catalog = try await center.store().catalog(sessionID: sessionID)
            let page = try await center.store().page(sessionID: sessionID, from: desired.from,
                                                     through: desired.through, after: target, limit: 600)
            guard request == generation else { return }
            raw = page.slice
            past = newPast
            cursor = target
            self.next = page.nextCursor
            selection = desired
            portOptions = catalog.ports
            deviceOptions = catalog.devices
            metricOptions = catalog.metrics
            apply(continuing: direction == 1 && playing)
        } catch { if request == generation { center.error = error.localizedDescription; playing = false } }
    }

    func apply(continuing: Bool = false) {
        guard let raw else { return }
        if !continuing { playing = false }
        position = 0
        event = nil
        before = nil
        after = nil
        selection.portID = port
        selection.deviceID = device
        selection.metricID = metric
        let view = selection.filter(raw)
        filtered = view
        var segment = 0
        var last: Date?
        let key = series
        let boundaries = raw.events.filter { ["system.sleep", "system.wake", "observation.gap"].contains($0.kind) }.map(\.time)
        points = view.frames.enumerated().compactMap { i, frame in
            guard let reading = frame.readings.first(where: { $0.id == key }) else {
                last = nil
                return nil
            }
            if let last {
                if frame.time.timeIntervalSince(last) > 6 || boundaries.contains(where: { $0 > last && $0 <= frame.time }) {
                    segment += 1
                }
            } else { segment += 1 }
            last = frame.time
            return HistoryPoint(id: i, time: frame.time, value: reading.value, segment: segment)
        }
    }

    func seek(_ date: Date) {
        guard let frames = filtered?.frames else { return }
        playing = false
        position = frames.indices.min { abs(frames[$0].time.timeIntervalSince(date)) < abs(frames[$1].time.timeIntervalSince(date)) } ?? 0
    }

    func inspect(_ item: DiagnosticEvent, center: FlightCenter) async {
        guard let id = raw?.session.id else { return }
        seek(item.time)
        event = item
        before = nil
        after = nil
        do {
            let sample = try await center.store().load(sessionID: id, from: item.time.addingTimeInterval(-60),
                                                       through: item.time.addingTimeInterval(60))
            guard event?.id == item.id else { return }
            before = sample.frames.last { $0.time < item.time }
            after = sample.frames.first { $0.time >= item.time }
        } catch { center.error = error.localizedDescription }
    }

    func play(center: FlightCenter) async {
        while playing && !Task.isCancelled {
            guard let page = filtered else { break }
            let frames = page.frames
            if position + 1 < frames.count {
                let elapsed = frames[position + 1].time.timeIntervalSince(frames[position].time)
                let index = position
                // Compress long inactive intervals, never synthesize intermediate samples.
                do { try await Task.sleep(for: .seconds(max(0.06, min(2, elapsed / speed)))) }
                catch { break }
                if playing && position == index { position += 1 }
            } else if next != nil {
                await load(page.session.id, center: center, direction: 1)
                guard !Task.isCancelled && center.error == nil else { break }
                playing = true
            } else { playing = false }
        }
    }
}
