// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import ScopeCore
import Susuwatari

struct ProcessesView: View {
    let monitor: Monitor
    let compact: Bool
    @State private var filter = ""
    @State private var order: ProcessOrder = .cpu
    @State private var ascending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(tr("Find a name or PID"), text: $filter).textFieldStyle(.roundedBorder)
                Picker(tr("Sort"), selection: $order) {
                    ForEach(ProcessOrder.allCases, id: \.self) { option in
                        Text(translated(option.title)).tag(option)
                    }
                }.labelsHidden().fixedSize()
                Button { ascending.toggle() } label: {
                    Image(systemName: ascending ? "arrow.up" : "arrow.down")
                }.help(tr("Reverse sort direction"))
            }
            ProcessResults(monitor: monitor, compact: compact, filter: filter, order: $order, ascending: $ascending)
            Text(tr("100% CPU equals one logical core. GPU time sums concurrent queues. CPU power is an interval mean and energy is cumulative. Missing or restricted readings show —."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(compact ? 14 : 20)
        .onChange(of: order) { _, value in ascending = value == .name || value == .pid }
    }
}

private struct ProcessResults: View {
    let monitor: Monitor
    let compact: Bool
    let filter: String
    @Binding var order: ProcessOrder
    @Binding var ascending: Bool
    @State private var measuredOnly = false
    @State private var copyLabel = "Copy list"

    var body: some View {
        let processes = monitor.snapshot?.processes
        let rows = order.ordered(processes ?? [], filter: filter, ascending: ascending, measuredOnly: measuredOnly)
        HStack {
            Text(tr("{0} processes", rows.count)).foregroundStyle(.secondary)
            Spacer()
            Toggle(tr("With readings only"), isOn: $measuredOnly).disabled(order == .name || order == .pid)
            Button(translated(copyLabel)) { copy(rows) }.disabled(rows.isEmpty)
                .help(tr("Copy filtered process names, PIDs and readings as JSON"))
        }.font(.callout)
        if processes == nil {
            ContentUnavailableView(tr("Waiting for process data"), systemImage: "list.bullet.rectangle",
                description: Text(tr("macOS controls access to process counters.")))
        } else if rows.isEmpty {
            ContentUnavailableView(tr("No matching processes"), systemImage: "magnifyingglass")
        } else {
            if !compact {
                HStack(spacing: 8) {
                    heading(.name)
                    ForEach(columns, id: \.self) { key in
                        heading(key).frame(width: width(key), alignment: .trailing)
                    }
                }.font(.caption).padding(.horizontal, 10)
                Divider()
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { p in
                        if compact {
                            compactRow(p)
                        } else {
                            HStack(spacing: 8) {
                                Text(p.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                ForEach(columns, id: \.self) { key in
                                    Text(display(p, key)).frame(width: width(key), alignment: .trailing)
                                }
                            }.font(.callout).padding(.vertical, 7).padding(.horizontal, 10)
                        }
                        Divider()
                    }
                }.monospacedDigit().textSelection(.enabled)
            }
            .id(order.rawValue + filter + String(ascending) + String(measuredOnly))
        }
    }

    private func copy(_ rows: [ProcessReading]) {
        do {
            let json = try JSONEncoder().encode(rows)
            NSPasteboard.general.clearContents()
            copyLabel = NSPasteboard.general.setString(String(decoding: json, as: UTF8.self), forType: .string) ? "Copied" : "Copy failed"
        } catch { copyLabel = "Copy failed" }
        Task {
            try? await Task.sleep(for: .seconds(2))
            copyLabel = "Copy list"
        }
    }

    private var columns: [ProcessOrder] { [.pid, .cpu, .memory, .gpu, .power, .energy] }

    private func heading(_ key: ProcessOrder) -> some View {
        Button {
            if order == key { ascending.toggle() } else { order = key }
        } label: {
            HStack(spacing: 3) {
                if key != .name { Spacer(minLength: 0) }
                Text(translated(key.title))
                if order == key { Image(systemName: ascending ? "chevron.up" : "chevron.down") }
                if key == .name { Spacer() }
            }
            .contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(order == key ? Palette.accent : Color.secondary)
    }

    private func width(_ key: ProcessOrder) -> CGFloat {
        switch key {
        case .pid: 52
        case .cpu: 64
        case .memory: 89
        case .gpu: 78
        case .power: 66
        case .energy: 80
        case .name: 130
        }
    }

    private func display(_ p: ProcessReading, _ key: ProcessOrder) -> String {
        guard let value = key.value(p) else { return "—" }
        switch key {
        case .memory: return Metric.Unit.bytes.formatted(value)
        case .pid: return String(p.pid)
        case .power: return String(format: "%.3f", value)
        case .energy: return String(format: "%.2f", value)
        default: return String(format: "%.1f", value)
        }
    }

    private func compactRow(_ p: ProcessReading) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(p.name).fontWeight(.medium)
                Spacer()
                Text("PID \(p.pid)").foregroundStyle(.secondary)
            }
            Text("CPU " + display(p, .cpu) + "%   ·   " + display(p, .memory))
            Text("GPU " + display(p, .gpu) + " ms/s   ·   " + display(p, .power) + " W   ·   " + display(p, .energy) + " J")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(.vertical, 7)
    }
}
