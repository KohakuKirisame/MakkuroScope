// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Calcifer
import Susuwatari
import ScopeCore

struct PerformanceInspector: View {
    let monitor: Monitor
    let compact: Bool
    @State private var grouped = false
    @State private var selected = Activity.use

    private enum Activity: String, CaseIterable {
        case use = "Activity"
        case frequency = "Frequency"
        case energy = "Power"

        var suffix: String {
            switch self {
            case .use: ""
            case .frequency: ".mhz"
            case .energy: ".watts"
            }
        }
    }

    var body: some View {
        let suffix = selected.suffix
        let includeGroup: (SiliconGroup) -> Bool = { [grouped] group in
            grouped ? group.id != "cpu" : ["cpu", "gpu", "ane"].contains(group.id)
        }
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                LiveSnapshot(monitor: monitor) { snapshot in
                    Text(snapshot.silicon.processor ?? tr("Processor")).font(.headline)
                }
                Spacer()
                Picker(tr("Grouping"), selection: $grouped) {
                    Text(tr("Overall")).tag(false)
                    Text(tr("Clusters")).tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 177)
            }
            LiveSnapshot(monitor: monitor) { snapshot in
                if snapshot.silicon.status != "Sampled" {
                    Text(translated(snapshot.silicon.status)).font(.callout).foregroundStyle(.secondary)
                }
                Grid(alignment: .trailing, horizontalSpacing: compact ? 8 : 24, verticalSpacing: 10) {
                    GridRow {
                        Text(tr("Engine")).gridColumnAlignment(.leading)
                        Text(tr("Active"))
                        Text(tr("Frequency"))
                        Text(tr("Power"))
                    }.font(.caption).foregroundStyle(.secondary)
                    ForEach(snapshot.silicon.groups.filter(includeGroup)) { group in
                        Divider()
                        GridRow {
                            HStack(spacing: 5) {
                                Text(compact ? group.id.uppercased() : translated(group.name)).fontWeight(.medium)
                                if !compact, let count = group.coreCount {
                                    Text(tr("· {0} cores", count)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                if !compact, let usage = group.utilizationPercent {
                                    ProgressView(value: usage, total: 100).tint(Palette.accent).frame(width: 86)
                                }
                            }
                            Text(Metric.Unit.percent.formatted(group.utilizationPercent))
                            Text(Metric.Unit.frequency.formatted(group.frequencyMHz))
                            Text(Metric.Unit.power.formatted(group.watts))
                        }
                        .font(compact ? .callout : .body).monospacedDigit()
                        .help(translated(group.source))
                    }
                }
            }
            Text(tr("Activity uses time in active states. Frequency is weighted by active time. Power comes from energy counters. A dash means no reading."))
                .font(.caption).foregroundStyle(.secondary)
            DisclosureGroup(tr("Counter sources")) {
                VStack(alignment: .leading, spacing: 7) {
                    LiveSnapshot(monitor: monitor) { snapshot in
                        ForEach(snapshot.silicon.groups.filter(includeGroup)) { group in
                            Text("**\(translated(group.name))**  \(translated(group.source))")
                        }
                    }
                }.font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
            }
            Picker(tr("Chart"), selection: $selected) {
                ForEach(Activity.allCases, id: \.self) { Text(translated($0.rawValue)).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            LiveSnapshot(monitor: monitor) { snapshot in
                let ids = snapshot.silicon.groups.filter(includeGroup).map { $0.id + suffix }
                MetricTiles(monitor: monitor, ids: ids, compact: compact)
            }
        }
        Divider()
        LiveSnapshot(monitor: monitor) { snapshot in
            let system = snapshot.system
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(tr("Memory")).font(.headline)
                    Spacer()
                    Text(tr("Pressure · ") + (system.memoryPressure.map { translated($0.capitalized) } ?? tr("Unavailable")))
                        .foregroundStyle(pressureColor(system.memoryPressure)).font(.callout.weight(.medium))
                }
                capacity(label: tr("Used"), used: system.memoryUsedBytes, total: snapshot.physicalMemoryBytes)
                HStack {
                    Text(tr("Compressed"))
                    Spacer()
                    Text(bytes(system.compressedBytes)).monospacedDigit()
                }
                capacity(label: tr("Swap"), used: system.swapUsedBytes, total: system.swapTotalBytes)
            }
        }
        Divider()
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Storage and network")).font(.headline)
            LiveSnapshot(monitor: monitor) { snapshot in
                capacity(label: tr("Startup volume free"), used: snapshot.system.diskFreeBytes, total: snapshot.system.diskTotalBytes)
            }
            MetricTiles(monitor: monitor, ids: ["disk.read", "disk.write", "network.in", "network.out"], compact: compact)
            Text(tr("Disk rates cover physical drives. Network rates cover Ethernet and Wi-Fi. Charts show the latest 90 samples."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func pressureColor(_ value: String?) -> Color {
        switch value {
        case "critical": .red
        case "warning": .orange
        case "normal": .teal
        default: .secondary
        }
    }

    private func bytes(_ n: UInt64?) -> String { Metric.Unit.bytes.formatted(n.map { Double($0) }) }

    private func capacity(label: String, used: UInt64?, total: UInt64?) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(label)
                Spacer()
                Text(bytes(used) + " / " + bytes(total)).monospacedDigit()
            }
            if let used, let total, total > 0, used <= total {
                ProgressView(value: Double(used), total: Double(total)).tint(Palette.accent)
            }
        }
    }
}

struct SensorsView: View {
    let monitor: Monitor
    let compact: Bool
    @State private var search = ""
    @State private var kind: SensorReading.Kind?
    @State private var ascending = true
    @State private var byValue = false

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                TextField(tr("Search sensor or SMC key"), text: $search)
                    .textFieldStyle(.roundedBorder)
                Button { ascending.toggle() } label: { Image(systemName: ascending ? "arrow.up" : "arrow.down") }
                    .help(tr("Reverse sort direction"))
                if kind != nil {
                    Picker(tr("Sort"), selection: $byValue) {
                        Text(tr("Key")).tag(false)
                        Text(tr("Value")).tag(true)
                    }.labelsHidden().fixedSize()
                }
            }
            Picker(tr("Sensor type"), selection: $kind) {
                Text(tr("All")).tag(SensorReading.Kind?.none)
                ForEach(SensorReading.Kind.allCases, id: \.self) { type in
                    Text(compact ? type.unit : translated(type.rawValue.capitalized)).tag(Optional(type))
                }
            }.labelsHidden().pickerStyle(.segmented)
            SensorResults(monitor: monitor, compact: compact, search: search, kind: kind, ascending: ascending, byValue: byValue)
        }.padding(compact ? 14 : 20)
    }
}

private struct SensorResults: View {
    let monitor: Monitor
    let compact: Bool
    let search: String
    let kind: SensorReading.Kind?
    let ascending: Bool
    let byValue: Bool

    private var sensors: [SensorOption] {
        let filtered = (monitor.sensorOptions ?? []).filter {
            (kind == nil || kind == $0.kind) &&
            (search.isEmpty || $0.key.localizedCaseInsensitiveContains(search) || translated($0.name).localizedCaseInsensitiveContains(search))
        }
        return filtered.sorted { left, right in
            if byValue && kind != nil {
                let l = monitor.metricValues[left.id]?.value
                let r = monitor.metricValues[right.id]?.value
                if l != r {
                    guard let l else { return false }
                    guard let r else { return true }
                    return ascending ? l < r : l > r
                }
            }
            return ascending ? left.key < right.key : left.key > right.key
        }
    }

    var body: some View {
        let rows = sensors
        Text(tr("{0} channels · AppleSMC · Family labels marked ≈ are inferred from key names.", rows.count))
            .foregroundStyle(.secondary).font(.caption)
        if monitor.sensorOptions == nil {
            ContentUnavailableView(tr("Sensor data unavailable"), systemImage: "thermometer")
        } else if rows.isEmpty {
            ContentUnavailableView(tr("No matching sensors"), systemImage: "magnifyingglass")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { reading in
                        HStack(spacing: 12) {
                            Image(systemName: symbol(reading.kind)).foregroundStyle(Palette.accent).frame(width: 16)
                            Text(reading.key).font(.system(.body, design: .monospaced)).frame(width: 47, alignment: .leading)
                            Text((reading.inferred ? "≈ " : "") + translated(reading.name)).lineLimit(1).foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            LiveMetricText(monitor: monitor, id: reading.id)
                            let pinned = (compact ? monitor.panelPins : monitor.windowPins).contains(reading.id)
                            Button { toggle(reading.id) } label: {
                                Image(systemName: pinned ? "pin.fill" : "pin")
                            }.buttonStyle(.borderless).help(pinned ? tr("Unpin") : tr("Pin to Overview"))
                        }.padding(.vertical, 4)
                        Divider()
                    }
                }
            }
            .id((kind?.rawValue ?? "all") + search)
        }
    }

    private func toggle(_ id: String) {
        var ids = compact ? monitor.panelPins : monitor.windowPins
        if ids.contains(id) { ids.removeAll { $0 == id } } else { ids.append(id) }
        if compact { monitor.panelPins = ids } else { monitor.windowPins = ids }
    }

    private func symbol(_ kind: SensorReading.Kind) -> String {
        switch kind {
        case .fan: "fan"
        case .temperature: "thermometer.medium"
        case .power: "bolt"
        case .voltage: "waveform.path.ecg"
        }
    }
}
