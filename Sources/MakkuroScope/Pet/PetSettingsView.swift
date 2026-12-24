// SPDX-License-Identifier: AGPL-3.0-only

import Kotodama
import ScopeCore
import SwiftUI

struct PetSettingsView: View {
    let monitor: Monitor
    let compact: Bool
    @Bindable private var preferences = PetPreferences.shared
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Toggle(isOn: $preferences.enabled) {
                Text(tr("Desktop pet")).font(.headline)
            }.toggleStyle(.switch)
            HStack(spacing: compact ? 10 : 16) {
                Group {
                    if let sprite = preferences.sprite {
                        PetSpriteView(sprite: sprite, motion: .idle, gaze: nil, still: true)
                    } else {
                        CompanionPortrait(mood: .scout, small: true)
                    }
                }
                .frame(width: 60, height: 65)
                .padding(3).background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 7) {
                    Picker(tr("Desktop pet"), selection: Binding(get: { preferences.selected }, set: preferences.select)) {
                        Text(verbatim: "Makkuro").tag(nil as UUID?)
                        ForEach(preferences.installed, id: \.url) { item in
                            Text(verbatim: item.name).tag(UUID(uuidString: item.url.lastPathComponent))
                        }
                    }.labelsHidden().disabled(preferences.loading)
                    HStack {
                        importMenu
                        if preferences.loading { ProgressView().controlSize(.small) }
                        if preferences.selected != nil {
                            Button { removing = true } label: { Image(systemName: "trash") }
                                .help(tr("Remove imported copy")).accessibilityLabel(tr("Remove imported copy"))
                        }
                    }.disabled(preferences.loading)
                }
                .frame(maxWidth: 280)
            }
            if let error = preferences.failure {
                Label(errorText(error), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Text(tr("Drag to move, click for a line or right-click for options."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Toggle(tr("Show a random line every 8–20 minutes"), isOn: $preferences.bubbles)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            readings
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, urls.count == 1, url.isFileURL, !preferences.loading else { return false }
            preferences.load(url)
            return true
        }
        .task { await preferences.discover() }
        .confirmationDialog(tr("Remove imported copy"), isPresented: $removing, titleVisibility: .visible) {
            Button(tr("Remove"), role: .destructive) { preferences.removeCopy() }
            Button(tr("Cancel"), role: .cancel) {}
        } message: { Text(tr("The original pet stays in its source folder.")) }
    }

    private var importMenu: some View {
        Menu(tr("Import…")) {
            ForEach(["Codex", "Petdex"], id: \.self) { source in
                let items = preferences.sources.filter { $0.origin == source }
                Section(source) {
                    if items.isEmpty {
                        Text(tr("No local pets found"))
                    }
                    ForEach(items, id: \.url) { item in
                        Button { preferences.load(item.url) } label: { Text(verbatim: item.name) }
                    }
                }
            }
            Divider()
            Button(tr("File or folder…"), action: preferences.chooseFile)
            Button(tr("Refresh")) { Task { await preferences.discover() } }
        }
        .fixedSize()
    }

    private var readings: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("Live readings")).font(.subheadline.bold())
                Spacer()
                Text("\(preferences.pins.count)/\(PetPreferences.limit)").monospacedDigit().foregroundStyle(.secondary)
                Button(tr("Reset")) { preferences.pins = PetPreferences.defaults }
            }
            ForEach(preferences.pins, id: \.self) { id in
                let metric = monitor.metricOptions.first { $0.id == id }
                HStack(spacing: 5) {
                    Text(translated(metric?.name ?? id)).lineLimit(1).help(translated(metric?.name ?? id))
                    Spacer(minLength: 0)
                    LiveMetricText(monitor: monitor, id: id).foregroundStyle(.secondary).layoutPriority(1)
                    Button { move(id, step: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(id == preferences.pins.first).help(tr("Move up")).accessibilityLabel(tr("Move up"))
                    Button { move(id, step: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(id == preferences.pins.last).help(tr("Move down")).accessibilityLabel(tr("Move down"))
                    Button { preferences.pins.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                        .help(tr("Unpin")).accessibilityLabel(tr("Unpin"))
                }
                .font(.callout)
            }
            Menu {
                let groups = Dictionary(grouping: monitor.metricOptions, by: \.section)
                ForEach(groups.keys.sorted(), id: \.self) { group in
                    Menu(translated(group)) {
                        ForEach(groups[group] ?? []) { metric in
                            Button(translated(metric.name)) {
                                if preferences.pins.count < PetPreferences.limit, !preferences.pins.contains(metric.id) {
                                    preferences.pins.append(metric.id)
                                }
                            }.disabled(preferences.pins.contains(metric.id))
                        }
                    }
                }
            } label: { Label(tr("Add a reading"), systemImage: "plus") }
                .disabled(preferences.pins.count >= PetPreferences.limit).fixedSize()
        }
        .controlSize(.small)
        .frame(maxWidth: 520, alignment: .leading)
    }

    private func move(_ id: String, step: Int) {
        guard let index = preferences.pins.firstIndex(of: id), preferences.pins.indices.contains(index + step) else { return }
        preferences.pins.swapAt(index, index + step)
    }

    private func errorText(_ error: PetError) -> String {
        switch error {
        case .package: tr("Choose a Codex or Petdex package with pet.json and a local sprite sheet.")
        case .size: tr("Use a sprite sheet up to 20 MB, a ZIP up to 24 MB and a manifest up to 64 KB.")
        case .sheet: tr("Use a 1536 × 1872 or 1536 × 2288 PNG or WebP sprite sheet.")
        case .storage: tr("Could not update the local pet library.")
        }
    }
}
