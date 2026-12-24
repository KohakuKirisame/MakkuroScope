// SPDX-License-Identifier: AGPL-3.0-only

import SwiftUI
import Homura
import GriefSeed
import Susuwatari
import ScopeCore

/// Keep editing and assignment controls independent of per-sample session counters.
struct CableInventory: Equatable {
    struct Profile: Identifiable, Equatable {
        let id: UUID
        let name: String

        init(_ profile: CableProfile) {
            id = profile.id
            name = profile.name
        }
    }

    let profiles: [Profile]
    let attachments: [String: UUID]
    let assigned: [String: Profile]
    let available: [String: [Profile]]

    init(_ history: CableHistory) {
        profiles = history.profiles.map(Profile.init)
        attachments = history.current.mapValues(\.id)
        var matches: [String: Profile] = [:]
        var options: [String: [Profile]] = [:]
        for id in attachments.keys {
            if let profile = history.assigned(to: id) {
                matches[id] = Profile(profile)
            } else {
                options[id] = history.availableProfiles(for: id).map(Profile.init)
            }
        }
        assigned = matches
        available = options
    }
}

struct ProfileAssignment: View {
    let monitor: Monitor
    let portID: String
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let profile = monitor.cableInventory.assigned[portID] {
                Button {
                    monitor.page = .cables
                } label: {
                    Label(profile.name, systemImage: "bookmark.fill")
                }
            } else {
                HStack {
                    TextField(tr("Cable name"), text: $name)
                    Button(tr("Save cable")) {
                        monitor.updateProfiles { $0.create(portID: portID, name: name) }
                        name = ""
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let available = monitor.cableInventory.available[portID], !available.isEmpty {
                    Menu(tr("Assign existing cable…")) {
                        ForEach(available) { item in
                            Button(item.name) { monitor.updateProfiles { $0.attach(item.id, to: portID) } }
                        }
                    }.fixedSize()
                }
                Text(tr("Automatic matching requires a unique cable identity. Other cables need manual assignment on each connection."))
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
        let profiles = monitor.cableInventory.profiles
        LiveSnapshot(monitor: monitor) { snapshot in
            connections(snapshot)
        }
        if let issue = monitor.archiveIssue { Text(translated(issue)).foregroundStyle(.orange) }
        if profiles.isEmpty {
            ContentUnavailableView(tr("No saved cables"), systemImage: "bookmark",
                description: Text(tr("Select a connected port, then name its cable to start a local history.")))
            Button(tr("View ports")) { monitor.page = .ports }
        } else {
            Text(tr("Cable comparison")).font(.headline)
            Text(tr("Best negotiated rates by protocol · observed connections with no recorded fault increments"))
                .font(.caption).foregroundStyle(.secondary)
            ForEach(profiles) { profile in
                Button {
                    selected = profile.id
                } label: {
                    CableSummary(monitor: monitor, profileID: profile.id)
                        .padding(12)
                        .background((selected ?? profiles.first?.id) == profile.id ? Palette.accent.opacity(0.14) : Color.secondary.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            if let profile = profiles.first(where: { $0.id == selected }) ?? profiles.first {
                Divider()
                HStack {
                    TextField(tr("New name"), text: $editName)
                    Button(tr("Rename")) {
                        monitor.updateProfiles { $0.rename(profile.id, to: editName) }
                        editName = ""
                    }.disabled(editName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(role: .destructive) { deleting = true } label: { Image(systemName: "trash") }
                        .help(tr("Delete cable and its saved sessions"))
                }
                .onChange(of: profile.id) { editName = "" }
                .disabled(monitor.archiveIssue != nil)
                .confirmationDialog(tr("Delete {0} and its history?", profile.name), isPresented: $deleting, titleVisibility: .visible) {
                    Button(tr("Delete cable"), role: .destructive) {
                        monitor.updateProfiles { $0.remove(profile.id) }
                        selected = nil
                    }
                }
                CableSessions(monitor: monitor, profileID: profile.id, compact: compact)
            }
        }
    }

    @ViewBuilder private func connections(_ snapshot: Snapshot) -> some View {
        let live = (snapshot.ports ?? []).filter { $0.connected == true && $0.kind.acceptsCable }
        let hdmi = snapshot.displays.hdmiCableSections
        if !live.isEmpty || !hdmi.isEmpty {
            Text(tr("Live connections")).font(.headline)
            ForEach(live) { port in
                VStack(alignment: .leading, spacing: 8) {
                    PortShortcut(monitor: monitor, port: port, displays: snapshot.displays)
                    if let ethernet = port.ethernet {
                        ReadingSections(items: ethernet.cableSections, compact: compact)
                        if let uplink = port.usbUplink { Readings(section: uplink.section, compact: compact) }
                    }
                    if port.kind.usesAccessoryManager, let declaration = port.detailSections.first(where: { $0.title == "Cable declaration / E-marker" }) {
                        DisclosureGroup(tr("Cable declaration / E-marker")) {
                            Readings(section: declaration, compact: compact)
                        }
                    }
                }
            }
            ReadingSections(items: hdmi, compact: compact)
            Divider()
        }
    }
}

private struct CableSummary: View {
    let monitor: Monitor
    let profileID: UUID

    var body: some View {
        if let profile = monitor.cables.profiles.first(where: { $0.id == profileID }) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(profile.name).fontWeight(.medium)
                    Spacer()
                    let score = profile.stability
                    Text(score.score.map { "\($0)% · \(score.clean)/\(score.assessed)" } ?? tr("No score"))
                    Image(systemName: "chevron.right").font(.caption)
                }
                let best = bestRates(profile)
                let mode = profile.latest?.capabilities.first { $0.label == "Observed display mode" }?.value
                Text(best.isEmpty ? mode ?? tr("No negotiated rates recorded") : best)
                    .font(.callout).foregroundStyle(.secondary)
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

private struct CableSessions: View {
    let monitor: Monitor
    let profileID: UUID
    let compact: Bool

    var body: some View {
        if let profile = monitor.cables.profiles.first(where: { $0.id == profileID }) {
            Text(tr("{0} · {1} observed sessions", profile.name, profile.records.count)).font(.headline)
            Text(tr("The most recent 200 sessions are saved on this Mac.")).font(.caption).foregroundStyle(.secondary)
            ForEach(profile.records.reversed()) { record in
                VStack(alignment: .leading, spacing: 7) {
                    Text(localDate(record.started, date: .abbreviated, time: .standard)).fontWeight(.medium)
                    Text(tr("{0} · {1} s observed", record.portID, Int(record.lastSeen.timeIntervalSince(record.started))))
                    if !record.speedLabel.isEmpty { Text(record.speedLabel) }
                    if let resistance = record.resistanceMilliohms {
                        Text(String(format: tr("Cable estimate %.1f mΩ"), resistance))
                    }
                    Text(record.failures.map { tr("{0} fault counter increments", $0) } ?? tr("No comparable fault counters"))
                        .foregroundStyle(.secondary)
                    if !record.capabilities.isEmpty || !record.increments.isEmpty {
                        DisclosureGroup(tr("Capabilities and counters")) {
                            let counters = record.increments.keys.sorted().map {
                                HardwareField($0, record.increments[$0].map(String.init))
                            }
                            Readings(section: .init(tr("Connection details"), record.capabilities + counters), compact: compact)
                        }
                    }
                }
                Divider()
            }
        }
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
        let sameConnection = attachment != nil && monitor.cableInventory.attachments[portID] == attachment
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Cable resistance · {0}", portID)).font(.title2.bold())
            Text(tr("Enter simultaneous meter readings at both cable ends. Use measured volts and current. PD ratings cannot measure voltage drop."))
            HStack {
                TextField(tr("Source V"), text: $source)
                TextField(tr("Sink V"), text: $sink)
                TextField(tr("Current A"), text: $amps)
                Button(tr("Add")) {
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
            if error { Text(tr("Use positive readings with source voltage ≥ sink voltage.")).foregroundStyle(.orange) }
            if !sameConnection { Text(tr("Connection changed. Start a new series.")).foregroundStyle(.orange) }
            Text(tr("{0} samples · median (source V − sink V) / current", drop.samples.count))
            Text(drop.medianMilliohms.map { String(format: "%.1f mΩ", $0) } ?? tr("At least three samples required"))
            HStack {
                Button(tr("Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Save estimate")) {
                    monitor.updateProfiles { $0.setResistance(drop.medianMilliohms, for: portID) }
                    dismiss()
                }.disabled(!sameConnection || drop.medianMilliohms == nil)
            }
        }
        .padding(22).frame(width: 465)
    }
}
