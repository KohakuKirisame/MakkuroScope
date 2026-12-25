// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Kotodama
import ScopeCore
import SwiftUI

struct PetSettingsView: View {
    let monitor: Monitor
    let compact: Bool
    @Bindable private var preferences = PetPreferences.shared
    @State private var thumbnails = PetThumbnails()

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                Toggle(isOn: $preferences.enabled) {
                    Text(tr("Desktop pet")).font(.headline)
                }.toggleStyle(.switch)
                Spacer(minLength: 0)
                if preferences.loading { ProgressView().controlSize(.small) }
                Button(action: preferences.openLibrary) {
                    if compact {
                        Image(systemName: "folder")
                    } else {
                        Label(tr("Open Pet Folder"), systemImage: "folder")
                    }
                }
                .help(tr("Open Pet Folder"))
                .accessibilityLabel(tr("Open Pet Folder"))
                .accessibilityIdentifier("open-pet-folder")
                importMenu.disabled(preferences.loading)
            }
            .frame(maxWidth: 520)
            let gap: CGFloat = compact ? 6 : 12
            LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 70 : 104), spacing: gap)], spacing: gap) {
                ForEach(BuiltInPet.allCases) { pet in
                    PetChoice(choice: .builtIn(pet), title: tr(pet.title), compact: compact, thumbnails: thumbnails)
                }
                ForEach(preferences.installed, id: \.id) { item in
                    let title = item.name == item.id.uuidString ? tr("Unavailable") : item.name
                    PetChoice(choice: .imported(item.id), title: title, compact: compact, thumbnails: thumbnails)
                }
            }
            .frame(maxWidth: 520)
            .disabled(preferences.loading)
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
        .task(id: ObjectIdentifier(thumbnails)) { await preferences.discover() }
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
            Button(tr("Refresh")) { thumbnails = PetThumbnails() }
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

    private func errorText(_ error: PetPreferences.Failure) -> String {
        switch error {
        case .unavailable(let choice): choice.loadError
        case .file(.package): tr("Choose a Codex or Petdex package with pet.json and a local sprite sheet.")
        case .file(.size): tr("Use a sprite sheet up to 20 MB, a ZIP up to 24 MB and a manifest up to 64 KB.")
        case .file(.sheet): tr("Use a 1536 × 1872 or 1536 × 2288 PNG or WebP sprite sheet.")
        case .file(.storage): tr("Could not update the local pet library.")
        }
    }
}

/// Serialize decoding away from the main actor. Only small idle frames survive
/// in this cache, which is scoped to the current settings visit and refresh.
private actor PetThumbnails {
    private let images = NSCache<NSURL, CGImage>()

    init() { images.countLimit = 48 }

    func image(for choice: PetSelection, at url: URL) throws -> CGImage {
        try Task.checkCancellation()
        if let image = images.object(forKey: url as NSURL) { return image }
        let image: CGImage
        switch choice {
        case .builtIn(let pet):
            guard let frame = try PetSprite(builtIn: pet).frame(0) else { throw PetError.sheet }
            image = frame
        case .imported:
            image = try PetPackage.thumbnail(from: url)
        }
        images.setObject(image, forKey: url as NSURL)
        return image
    }
}

private struct PetChoice: View {
    let choice: PetSelection
    let title: String
    let compact: Bool
    let thumbnails: PetThumbnails
    private let preferences = PetPreferences.shared
    @State private var thumbnail: CGImage?
    @State private var unavailable = false
    @State private var removing = false

    private var description: String {
        let origin = switch choice {
        case .builtIn: tr("Built-in")
        case .imported: tr("Imported")
        }
        return title + " · " + (unavailable ? choice.loadError : origin)
    }

    var body: some View {
        let selected = preferences.selected == choice
        let height: CGFloat = compact ? 48 : 72
        let shape = RoundedRectangle(cornerRadius: 12)
        Button {
            preferences.select(choice)
        } label: {
            VStack(spacing: 6) {
                Group {
                    if let thumbnail {
                        Image(decorative: thumbnail, scale: 2).resizable().interpolation(.high).scaledToFit()
                    } else if unavailable {
                        Image(systemName: "exclamationmark.triangle").font(.title2).foregroundStyle(.orange)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: height * 192 / 208, height: height)
                Text(verbatim: title).font(.caption.weight(selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .padding(.horizontal, 3).padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(selected ? Palette.selected : Palette.sidebar, in: shape)
            .overlay(shape.strokeBorder(selected ? Palette.accent : .secondary.opacity(0.2),
                                        lineWidth: selected ? 2 : 1))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.white, Palette.accent).padding(4)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(description)
        .accessibilityLabel(description)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([choice.resourceURL])
            } label: { Label(tr("Show in Finder"), systemImage: "folder") }
        }
        .overlay(alignment: .topLeading) {
            if case .imported(let id) = choice {
                if selected || unavailable {
                    Button { removing = true } label: {
                        Image(systemName: "trash").frame(width: 20, height: 20)
                            .background(Palette.surface, in: Circle())
                    }
                    .buttonStyle(.plain).padding(3)
                    .help(tr("Remove imported copy")).accessibilityLabel(tr("Remove imported copy"))
                    .confirmationDialog(tr("Remove imported copy"), isPresented: $removing, titleVisibility: .visible) {
                        Button(tr("Remove"), role: .destructive) { preferences.removeCopy(id) }
                        Button(tr("Cancel"), role: .cancel) {}
                    } message: { Text(tr("The original pet stays in its source folder.")) }
                } else {
                    Image(systemName: "tray.and.arrow.down").font(.caption).foregroundStyle(.secondary)
                        .padding(5).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
        }
        .task(id: ObjectIdentifier(thumbnails)) {
            let image = try? await thumbnails.image(for: choice, at: choice.resourceURL)
            guard !Task.isCancelled else { return }
            thumbnail = image
            unavailable = image == nil
        }
        .onDisappear { thumbnail = nil }
    }
}
