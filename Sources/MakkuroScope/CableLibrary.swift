// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Homura
import GriefSeed
import Susuwatari

struct ProfileAssignment: View {
    let monitor: Monitor
    let portID: String
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let profile = monitor.cables.assigned(to: portID) {
                Button {
                    monitor.page = .cables
                } label: {
                    Label(profile.name, systemImage: "bookmark.fill")
                }
            } else {
                HStack {
                    TextField("Cable name", text: $name)
                    Button("Save cable") {
                        monitor.updateProfiles { $0.create(portID: portID, name: name) }
                        name = ""
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                let available = monitor.cables.availableProfiles(for: portID)
                if !available.isEmpty {
                    Menu("Assign existing cable…") {
                        ForEach(available) { item in
                            Button(item.name) { monitor.updateProfiles { $0.attach(item.id, to: portID) } }
                        }
                    }.fixedSize()
                }
                Text("Automatic matching requires a unique cable identity. Other cables need manual assignment on each connection.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.disabled(monitor.archiveIssue != nil)
    }
}

struct CableLibrary: View {
    let monitor: Monitor
    let compact: Bool
    @State private var selected: UUID?
    @State private var editName = ""
    @State private var deleting = false

    var body: some View {
        let profiles = monitor.cables.profiles
        if let issue = monitor.archiveIssue { Text(issue).foregroundStyle(.orange) }
        if profiles.isEmpty {
            ContentUnavailableView("No saved cables", systemImage: "bookmark",
                description: Text("Select a connected port, then name its cable to start a local history."))
            Button("View ports") { monitor.page = .ports }
        } else {
            Text("Cable comparison").font(.headline)
            Text("Best negotiated rates by protocol · observed connections with no recorded fault increments")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(profiles) { profile in
                Button {
                    selected = profile.id
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(profile.name).fontWeight(.medium)
                            Spacer()
                            let score = profile.stability
                            Text(score.score.map { "\($0)% · \(score.clean)/\(score.assessed)" } ?? "No score")
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        let best = bestRates(profile)
                        Text(best.isEmpty ? "No negotiated rates recorded" : best)
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background((selected ?? profiles.first?.id) == profile.id ? Color.teal.opacity(0.14) : Color.secondary.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            if let profile = profiles.first(where: { $0.id == selected }) ?? profiles.first {
                Divider()
                HStack {
                    TextField("New name", text: $editName)
                    Button("Rename") {
                        monitor.updateProfiles { $0.rename(profile.id, to: editName) }
                        editName = ""
                    }.disabled(editName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(role: .destructive) { deleting = true } label: { Image(systemName: "trash") }
                        .help("Delete cable and its saved sessions")
                }
                .onChange(of: profile.id) { editName = "" }
                .disabled(monitor.archiveIssue != nil)
                .confirmationDialog("Delete \(profile.name) and its history?", isPresented: $deleting, titleVisibility: .visible) {
                    Button("Delete cable", role: .destructive) {
                        monitor.updateProfiles { $0.remove(profile.id) }
                        selected = nil
                    }
                }
                Text("\(profile.name) · \(profile.records.count) observed sessions").font(.headline)
                Text("The most recent 200 sessions are saved on this Mac.").font(.caption).foregroundStyle(.secondary)
                ForEach(profile.records.reversed()) { record in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(record.started.formatted(date: .abbreviated, time: .standard)).fontWeight(.medium)
                        Text("\(record.portID) · \(Int(record.lastSeen.timeIntervalSince(record.started))) s observed")
                        if !record.speedLabel.isEmpty { Text(record.speedLabel) }
                        if let resistance = record.resistanceMilliohms {
                            Text(String(format: "Cable estimate %.1f mΩ", resistance))
                        }
                        Text(record.failures.map { "\($0) fault counter increments" } ?? "No comparable fault counters")
                            .foregroundStyle(.secondary)
                        if !record.capabilities.isEmpty || !record.increments.isEmpty {
                            DisclosureGroup("Capabilities and counters") {
                                let counters = record.increments.keys.sorted().map {
                                    HardwareField($0, record.increments[$0].map(String.init))
                                }
                                Readings(section: .init("Connection details", record.capabilities + counters), compact: compact)
                            }
                        }
                    }
                    Divider()
                }
            }
        }
    }

    private func bestRates(_ profile: CableProfile) -> String {
        let best = profile.records.reduce(into: [String: Double]()) { result, record in
            result.merge(record.maxima, uniquingKeysWith: max)
        }
        return best.keys.sorted().compactMap { key in
            best[key].map { String(format: "%@ %g Gb/s", key, $0) }
        }.joined(separator: " · ")
    }
}

struct CableMeter: View {
    let monitor: Monitor
    let portID: String
    let attachment: UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var drop = CableDrop()
    @State private var source = ""
    @State private var sink = ""
    @State private var amps = ""
    @State private var error = false

    var body: some View {
        let sameConnection = attachment != nil && monitor.cables.current[portID]?.id == attachment
        VStack(alignment: .leading, spacing: 14) {
            Text("Cable resistance · \(portID)").font(.title2.bold())
            Text("Enter simultaneous meter readings at both cable ends. Use measured volts and current. PD ratings cannot measure voltage drop.")
            HStack {
                TextField("Source V", text: $source)
                TextField("Sink V", text: $sink)
                TextField("Current A", text: $amps)
                Button("Add") {
                    let style = FloatingPointFormatStyle<Double>.number
                    guard let a = try? Double(source, format: style),
                          let b = try? Double(sink, format: style),
                          let c = try? Double(amps, format: style),
                          drop.add(source: a, sink: b, amps: c) else { error = true; return }
                    error = false
                    source = ""
                    sink = ""
                    amps = ""
                }.disabled(!sameConnection)
            }
            if error { Text("Use positive readings with source voltage ≥ sink voltage.").foregroundStyle(.orange) }
            if !sameConnection { Text("Connection changed. Start a new series.").foregroundStyle(.orange) }
            Text("\(drop.samples.count) samples · median (source V − sink V) / current")
            Text(drop.medianMilliohms.map { String(format: "%.1f mΩ", $0) } ?? "At least three samples required")
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save estimate") {
                    monitor.updateProfiles { $0.setResistance(drop.medianMilliohms, for: portID) }
                    dismiss()
                }.disabled(!sameConnection || drop.medianMilliohms == nil)
            }
        }
        .padding(22).frame(width: 465)
    }
}
