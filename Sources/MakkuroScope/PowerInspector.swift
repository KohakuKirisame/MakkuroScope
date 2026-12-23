// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Charts
import Calcifer
import GriefSeed

struct PowerInspector: View {
    let monitor: Monitor
    let power: Power
    let compact: Bool
    @State private var selected = "battery-net"

    private var plots: [String] {
        monitor.trends.filter { !$0.value.points.isEmpty }.keys.sorted()
    }
    private func title(_ id: String) -> String {
        if id == "battery-level" { return "Battery charge" }
        if id == "battery-temperature" { return "Battery temperature" }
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Live power").font(.headline)
                Spacer()
                Button("Reset trends", action: monitor.resetTrends).controlSize(.small)
            }
            ForEach(power.channels) { channel in
                Button {
                    if channel.watts != nil { selected = channel.id }
                } label: {
                    HStack {
                        Image(systemName: "bolt.horizontal").foregroundStyle(.teal)
                        Text(channel.title)
                        Spacer()
                        Text(number(channel.watts, "W")).monospacedDigit()
                        Image(systemName: "chart.xyaxis.line").foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(channel.watts == nil)
            }
            if power.soleInputPortID != nil {
                Text("The attributed port input and system DC input share one meter.").font(.caption)
            }
            if power.channels.isEmpty { Text("No live meters reported.").foregroundStyle(.secondary) }
        }
        if let id = plots.contains(selected) ? selected : plots.first, let series = monitor.trends[id] {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Series", selection: Binding(get: { id }, set: { selected = $0 })) {
                    ForEach(plots, id: \.self) { Text(title($0)).tag($0) }
                }
                if let channel = monitor.channels[id] {
                    Text(channel.direction + " · " + channel.source).font(.caption).foregroundStyle(.secondary)
                }
                if let last = series.points.last, last.date != monitor.snapshot?.capturedAt {
                    Text("No current reading. Last sample at " + last.date.formatted(date: .abbreviated, time: .standard))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Chart(series.points) { point in
                    LineMark(x: .value("Time", point.date),
                             y: .value(unit(id), point.value),
                             series: .value("Observation", point.segment))
                        .foregroundStyle(Color.teal)
                    if point.id == series.points.last?.id {
                        PointMark(x: .value("Time", point.date), y: .value(unit(id), point.value))
                            .foregroundStyle(Color.teal)
                    }
                }
                .chartYAxisLabel(unit(id))
                .frame(height: compact ? 122 : 170)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: compact ? 2 : 4),
                          alignment: .leading, spacing: 10) {
                    statistic("Peak", series.peak, unit(id))
                    statistic("Minimum", series.minimum, unit(id))
                    statistic("Time mean", series.mean, unit(id))
                    if unit(id) == "W" { statistic("Net energy", series.wattHours, "Wh") }
                }
                Text("Plot shows up to 180 samples. Session totals cover \(series.seconds, specifier: "%.1f") observed seconds and exclude gaps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(14)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
        }
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Charging path estimate", value: number(monitor.resistance.milliohms, "mΩ"))
                .font(.headline)
            if let id = monitor.resistance.portID {
                Text("\(id) · \(monitor.resistance.count) distinct samples. Includes power supply, cable and connectors. Requires 12 samples, a 0.5 A span and a negative slope with R² ≥ 0.8.")
            } else {
                Text("Requires one identified input, a fixed PD contract and simultaneous DC voltage, current and power.")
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
        guard let value else { return "Unavailable" }
        return String(format: unit == "Wh" ? "%.4f %@" : "%.2f %@", value, unit)
    }
}
