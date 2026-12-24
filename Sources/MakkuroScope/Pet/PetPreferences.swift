// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Kotodama
import Observation
import UniformTypeIdentifiers

@MainActor @Observable
final class PetPreferences {
    static let shared = PetPreferences()
    static let defaults = ["battery.charge.watts", "system.consumption.watts"]
    static let limit = 6
    private static let library = URL.applicationSupportDirectory.appending(path: "MakkuroScope/Pets")
    private let store = UserDefaults.standard
    private(set) var selected: UUID?
    private(set) var sprite: PetPackage?
    private(set) var installed: [(url: URL, name: String)] = []
    private(set) var sources: [(origin: String, url: URL, name: String)] = []
    private(set) var loading = false
    private(set) var failure: PetError?
    @ObservationIgnored var onChange: (() -> Void)?

    var enabled: Bool {
        didSet {
            store.set(enabled, forKey: "pet.enabled")
            if enabled { loadIfNeeded() }
            onChange?()
        }
    }
    var bubbles: Bool {
        didSet {
            store.set(bubbles, forKey: "pet.bubbles")
            onChange?()
        }
    }
    var pins: [String] {
        didSet {
            store.set(pins, forKey: "pet.pins")
            onChange?()
        }
    }
    var activePins: [String] { enabled ? pins : [] }

    private init() {
        let defaults = UserDefaults.standard
        enabled = defaults.bool(forKey: "pet.enabled")
        bubbles = defaults.object(forKey: "pet.bubbles") as? Bool ?? true
        selected = defaults.string(forKey: "pet.selected").flatMap(UUID.init(uuidString:))
        let saved = defaults.stringArray(forKey: "pet.pins") ?? Self.defaults
        var seen = Set<String>()
        pins = Array(saved.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(Self.limit))
    }

    // Only scan the two local pet folders when the user opens the settings.
    func discover() async {
        let library = Self.library
        let result = await Task.detached(priority: .utility) {
            let home = URL.homeDirectory
            let codex = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap {
                $0.hasPrefix("/") ? URL(filePath: $0) : nil
            } ?? home.appending(path: ".codex")
            let roots = [("Codex", codex), ("Petdex", home.appending(path: ".petdex"))]
            let sources = roots.flatMap { origin, root in
                PetPackage.discover(in: root.appending(path: "pets")).map { (origin, $0.url, $0.name) }
            }
            return (PetPackage.discover(in: library), sources)
        }.value
        if !Task.isCancelled {
            installed = result.0.filter { UUID(uuidString: $0.url.lastPathComponent) != nil }
            sources = result.1
            loadIfNeeded()
        }
    }

    func loadIfNeeded() {
        if let selected, sprite == nil, !loading { select(selected) }
    }

    func select(_ id: UUID?) {
        guard !loading else { return }
        guard let id else {
            sprite = nil
            failure = nil
            selected = nil
            store.removeObject(forKey: "pet.selected")
            return
        }
        load(Self.library.appending(path: id.uuidString), existing: id)
    }

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.folder, .json, .zip, .png, .webP] + ["pet", "petdex"].compactMap {
            UTType(filenameExtension: $0)
        }
        panel.message = tr("Choose a pet folder, pet.json, ZIP, PNG or WebP sprite sheet.")
        if panel.runModal() == .OK, let url = panel.url { load(url) }
    }

    func load(_ url: URL, existing: UUID? = nil) {
        guard !loading else { return }
        loading = true
        failure = nil
        let library = Self.library
        Task {
            defer { loading = false }
            do {
                let (pet, id) = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let pet = try PetPackage(from: url)
                    let id = try existing ?? pet.install(in: library)
                    return (pet, id)
                }.value
                sprite = pet
                selected = id
                store.set(id.uuidString, forKey: "pet.selected")
                if existing == nil {
                    installed.append((library.appending(path: id.uuidString), pet.name))
                    enabled = true
                }
            } catch {
                failure = error as? PetError ?? .package
            }
        }
    }

    func removeCopy() {
        guard let selected, !loading else { return }
        let url = Self.library.appending(path: selected.uuidString)
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            installed.removeAll { $0.url.lastPathComponent == selected.uuidString }
            select(nil)
        } catch { failure = .storage }
    }
}
