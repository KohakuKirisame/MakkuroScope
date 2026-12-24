// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Charts
import Calcifer
import GriefSeed

struct PowerInspector: View {
    let monitor: Monitor
    let compact: Bool

    var body: some View {
        LiveSnapshot(monitor: monitor) { snapshot in
            if let power = snapshot.power {
                PowerReadings(monitor: monitor, power: power, compact: compact)
            } else {
                Text(tr("Power data unavailable"))
            }
        }
    }
}

private struct PowerReadings: View {
    let monitor: Monitor
    let power: Power
    let compact: Bool
    @State private var selected = "battery-net"

    private func title(_ id: String) -> String {
        if id == "battery-level" { return tr("Battery charge") }
        if id == "battery-temperature" { return tr("Battery temperature") }
        return monitor.channels[id]?.title ?? id
    }
    private func unit(_ id: String) -> String {
        switch id {
        case "battery-level": "%"
        case "battery-temperature": "°C"
        default: "W"
        }
    }

    var body: some View {
        MetricTiles(monitor: monitor, ids: ["battery.charge.watts", "system.consumption.watts"], compact: compact)
        if power.battery?.installed == true {
            MetricTiles(monitor: monitor, ids: ["battery.health", "battery.cycles", "battery.full", "battery.remaining"], compact: compact)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("Live power")).font(.headline)
                Spacer()
                Button(tr("Reset trends"), action: monitor.resetTrends).controlSize(.small)
            }
            ForEach(power.channels) { channel in
                Button {
                    if channel.watts != nil { selected = channel.id }
                } label: {
                    HStack {
                        Image(systemName: "bolt.horizontal").foregroundStyle(Palette.accent)
                        Text(translated(channel.title))
                        Spacer()
                        Text(number(channel.watts, "W")).monospacedDigit()
                        Image(systemName: "chart.xyaxis.line").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(channel.watts == nil)
            }
            if power.soleInputPortID != nil {
                Text(tr("The attributed port input and system DC input share one meter.")).font(.caption)
            }
            if power.channels.isEmpty { Text(tr("No live meters reported.")).foregroundStyle(.secondary) }
        }
        let plots = monitor.trends.filter { !$0.value.points.isEmpty }.keys.sorted()
        if let id = plots.contains(selected) ? selected : plots.first, let series = monitor.trends[id] {
            VStack(alignment: .leading, spacing: 12) {
                PowerSeriesPicker(options: plots.map { .init(id: $0, title: translated(title($0))) },
                                  displayedID: id, selected: $selected)
                    .equatable()
                if let channel = monitor.channels[id] {
                    Text(translated(channel.direction) + " · " + translated(channel.source)).font(.caption).foregroundStyle(.secondary)
                }
                if let last = series.points.last, last.date != monitor.snapshot?.capturedAt {
                    Text(tr("No current reading. Last sample at ") + localDate(last.date, date: .abbreviated, time: .standard))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Chart(series.points) { point in
                    LineMark(x: .value(tr("Time"), point.date),
                             y: .value(unit(id), point.value),
                             series: .value(tr("Observation"), point.segment))
                        .foregroundStyle(Palette.accent)
                    if point.id == series.points.last?.id {
                        PointMark(x: .value(tr("Time"), point.date), y: .value(unit(id), point.value))
                            .foregroundStyle(Palette.accent)
                    }
                }
                .chartYAxisLabel(unit(id))
                .frame(height: compact ? 122 : 170)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: compact ? 2 : 4),
                          alignment: .leading, spacing: 10) {
                    statistic(tr("Peak"), series.peak, unit(id))
                    statistic(tr("Minimum"), series.minimum, unit(id))
                    statistic(tr("Time mean"), series.mean, unit(id))
                    if unit(id) == "W" { statistic(tr("Net energy"), series.wattHours, "Wh") }
                }
                Text(tr("Plot shows up to 180 samples. Session totals cover {0} observed seconds and exclude gaps.", String(format: "%.1f", series.seconds)))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12))
        }
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent(tr("Charging path estimate"), value: number(monitor.resistance.milliohms, "mΩ"))
                .font(.headline)
            if let id = monitor.resistance.portID {
                Text(tr("{0} · {1} distinct samples. Includes power supply, cable and connectors. Requires 12 samples, a 0.5 A span and a negative slope with R² ≥ 0.8.", id, monitor.resistance.count))
            } else {
                Text(tr("Requires one identified input, a fixed PD contract and simultaneous DC voltage, current and power."))
            }
        }
        .font(.callout)
        ReadingSections(items: power.detailSections, compact: compact)
    }

    private func statistic(_ label: String, _ value: Double?, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(number(value, unit)).fontWeight(.medium).monospacedDigit()
        }
    }

    private func number(_ value: Double?, _ unit: String) -> String {
        guard let value else { return tr("Unavailable") }
        return String(format: unit == "Wh" ? "%.4f %@" : "%.2f %@", value, unit)
    }
}

// Keep an open menu intact when only the chart samples change.
private struct PowerSeriesPicker: View, Equatable {
    struct Option: Identifiable, Equatable {
        let id: String
        let title: String
    }

    let options: [Option]
    let displayedID: String
    @Binding var selected: String

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.displayedID == rhs.displayedID && lhs.options == rhs.options
    }

    var body: some View {
        Picker(tr("Series"), selection: Binding(get: { displayedID }, set: { selected = $0 })) {
            ForEach(options) { Text($0.title).tag($0.id) }
        }
    }
}
