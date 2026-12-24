// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import ScopeCore
import Calcifer

struct MetricTiles: View {
    let monitor: Monitor
    let ids: [String]
    let compact: Bool
    var columns = 4

    var body: some View {
        let layout = Array(repeating: GridItem(.flexible(), spacing: 10), count: compact ? 2 : min(columns, max(1, ids.count)))
        LazyVGrid(columns: layout, spacing: 10) {
            ForEach(ids, id: \.self) { id in
                let metric = monitor.metricOptions.first { $0.id == id }
                VStack(alignment: .leading, spacing: 5) {
                    Text(translated(metric?.name ?? id))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1).help(translated(metric?.name ?? id))
                    LiveMetricText(monitor: monitor, id: id)
                        .font(.system(size: compact ? 17 : 21, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
                    if let trend = monitor.tracks[id], trend.points.count >= 2 {
                        Sparkline(points: trend.points, fixedScale: metric?.unit == .percent)
                            .frame(height: compact ? 20 : 32)
                    } else {
                        Divider().frame(height: compact ? 20 : 32)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(compact ? 10 : 13)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.quaternary))
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct Sparkline: View {
    let points: [TrendPoint]
    let fixedScale: Bool

    var body: some View {
        let accent = Palette.accent
        Canvas { context, size in
            let recent = points.suffix(90)
            guard let start = recent.first, let end = recent.last else { return }
            let low = fixedScale ? 0 : min(0, recent.map(\.value).min() ?? 0)
            let high = fixedScale ? 100 : max(0.001, recent.map(\.value).max() ?? 0)
            let span = max(0.001, end.date.timeIntervalSince(start.date))
            var line = Path()
            var segment: Int?
            for sample in recent {
                let x = size.width * sample.date.timeIntervalSince(start.date) / span
                let y = 2 + (size.height - 4) * (high - sample.value) / (high - low)
                let point = CGPoint(x: x, y: y)
                if segment == sample.segment { line.addLine(to: point) } else { line.move(to: point) }
                segment = sample.segment
            }
            context.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

struct PinnedMetrics: View {
    let monitor: Monitor
    let compact: Bool

    var body: some View {
        let ids = compact ? monitor.panelPins : monitor.windowPins
        VStack(spacing: 9) {
            HStack {
                Text(tr("Live readings")).font(.headline)
                Spacer()
                Button { monitor.page = .customize } label: { Label(tr("Customize"), systemImage: "slider.horizontal.3") }
                    .buttonStyle(.link)
            }
            if !ids.isEmpty { MetricTiles(monitor: monitor, ids: ids, compact: compact) }
        }
    }
}

struct CustomizeMetrics: View {
    let monitor: Monitor
    let compact: Bool
    @State private var area: Destination
    @State private var search = ""
    enum Destination: String, CaseIterable {
        case overview = "Window"
        case panel = "Panel"
        case status = "Menu bar"
    }

    init(monitor: Monitor, compact: Bool) {
        self.monitor = monitor
        self.compact = compact
        _area = State(initialValue: compact ? .panel : .overview)
    }

    private var pins: [String] {
        get {
            switch area {
            case .overview: monitor.windowPins
            case .panel: monitor.panelPins
            case .status: monitor.statusPins
            }
        }
        nonmutating set {
            switch area {
            case .overview: monitor.windowPins = newValue
            case .panel: monitor.panelPins = newValue
            case .status: monitor.statusPins = newValue
            }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Picker(tr("Customize"), selection: $area) {
                ForEach(Destination.allCases, id: \.self) { Text(translated($0.rawValue)).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            HStack {
                Text(area == .status ? tr("Values beside the menu bar icon") : tr("Pinned on Overview"))
                    .font(.subheadline.bold())
                Spacer()
                Button(tr("Reset")) {
                    switch area {
                    case .overview: pins = Metric.overviewDefaults
                    case .panel: pins = ["cpu", "memory"]
                    case .status: pins = []
                    }
                }.controlSize(.small)
            }
            if area == .status {
                Text(tr("Choose up to three values. Clear all for the icon alone.")).font(.caption).foregroundStyle(.secondary)
            }
            if !pins.isEmpty {
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(pins, id: \.self) { id in
                            HStack {
                                Text(translated(monitor.metricOptions.first { $0.id == id }?.name ?? id)).lineLimit(1)
                                Spacer()
                                Button { move(id, by: -1) } label: { Image(systemName: "chevron.up") }
                                    .disabled(id == pins.first).help(tr("Move up"))
                                Button { move(id, by: 1) } label: { Image(systemName: "chevron.down") }
                                    .disabled(id == pins.last).help(tr("Move down"))
                                Button { pins.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                                    .help(tr("Unpin"))
                            }.controlSize(.small)
                        }
                    }
                }.frame(height: CGFloat(min(pins.count, 5)) * 30)
            }
            TextField(tr("Find a metric or sensor key"), text: $search)
                .textFieldStyle(.roundedBorder)
            let selected = Set(pins)
            let available = monitor.metricOptions.filter {
                !selected.contains($0.id) && (search.isEmpty || translated($0.name).localizedCaseInsensitiveContains(search)
                    || translated($0.section).localizedCaseInsensitiveContains(search) || $0.id.localizedCaseInsensitiveContains(search))
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(available) { metric in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(translated(metric.name))
                                Text(translated(metric.section)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            LiveMetricText(monitor: monitor, id: metric.id).foregroundStyle(.secondary)
                            Button { pins.append(metric.id) } label: { Image(systemName: "plus.circle") }
                                .buttonStyle(.borderless).help(tr("Pin ") + translated(metric.name))
                                .disabled(area == .status && selected.count >= 3)
                        }.padding(.vertical, 3)
                        Divider()
                    }
                }
            }.id(area.rawValue + search)
        }.padding(compact ? 14 : 20)
    }

    private func move(_ id: String, by step: Int) {
        guard let i = pins.firstIndex(of: id), pins.indices.contains(i + step) else { return }
        pins.swapAt(i, i + step)
    }
}
