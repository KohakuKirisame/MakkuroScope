// SPDX-License-Identifier: AGPL-3.0-only

import AppKit
import Kotodama
import Observation
import UniformTypeIdentifiers

@MainActor
extension PetSelection {
    var resourceURL: URL {
        switch self {
        case .builtIn(let pet): pet.atlasURL
        case .imported(let id): PetPreferences.library.appending(path: id.uuidString, directoryHint: .isDirectory)
        }
    }

    var loadError: String {
        switch self {
        case .builtIn: tr("This built-in pet could not be loaded. Choose another pet.")
        case .imported: tr("This imported pet is missing or damaged. Import it again or choose another pet.")
        }
    }
}

@MainActor @Observable
final class PetPreferences {
    enum Failure {
        case unavailable(PetSelection)
        case file(PetError)
    }

    static let shared = PetPreferences()
    static let defaults = ["battery.charge.watts", "system.consumption.watts"]
    static let limit = 6
    fileprivate static let library = URL.applicationSupportDirectory.appending(path: "MakkuroScope/Pets")
    private let store = UserDefaults.standard
    private(set) var selected: PetSelection {
        didSet { store.set(selected.storedValue, forKey: "pet.selected") }
    }
    private(set) var sprite: PetSprite?
    var displayName: String {
        switch selected {
        case .builtIn(let pet): tr(pet.title)
        case .imported: sprite?.name ?? tr("Imported")
        }
    }

    private(set) var installed: [(id: UUID, name: String)] = []
    private(set) var sources: [(origin: String, url: URL, name: String)] = []
    private(set) var loading = false
    private(set) var failure: Failure?
    @ObservationIgnored private var libraryRevision = 0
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
        selected = PetSelection(storedValue: defaults.string(forKey: "pet.selected"))
        let saved = defaults.stringArray(forKey: "pet.pins") ?? Self.defaults
        var seen = Set<String>()
        pins = Array(saved.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(Self.limit))
    }

    // Only scan the two local pet folders when the user opens the settings.
    func discover() async {
        let library = Self.library
        let revision = libraryRevision
        let result = await Task.detached(priority: .utility) {
            let home = URL.homeDirectory
            let codex = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap {
                $0.hasPrefix("/") ? URL(filePath: $0) : nil
            } ?? home.appending(path: ".codex")
            let roots = [("Codex", codex), ("Petdex", home.appending(path: ".petdex"))]
            let sources = roots.flatMap { origin, root in
                PetPackage.discover(in: root.appending(path: "pets")).map { (origin, $0.url, $0.name) }
            }
            return (PetPackage.discover(in: library, includingDamaged: true), sources)
        }.value
        guard !Task.isCancelled else { return }
        // A concurrent install or removal may have changed the library during the scan.
        guard revision == libraryRevision else { return await discover() }
        installed = result.0.compactMap { item in
            UUID(uuidString: item.url.lastPathComponent).map { ($0, item.name) }
        }
        sources = result.1
        if case .unavailable = failure { failure = nil }
        if case .imported(let id) = selected, !installed.contains(where: { $0.id == id }) {
            if sprite != nil {
                sprite = nil
                onChange?()
            }
            failure = .unavailable(selected)
        } else {
            loadIfNeeded()
        }
    }

    func loadIfNeeded() {
        if sprite == nil { select(selected) }
    }

    func select(_ choice: PetSelection) {
        load(choice.resourceURL, existing: choice)
    }

    func openLibrary() {
        do {
            try FileManager.default.createDirectory(at: Self.library, withIntermediateDirectories: true)
            guard NSWorkspace.shared.open(Self.library) else { throw PetError.storage }
        } catch { failure = .file(.storage) }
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

    func load(_ url: URL, existing: PetSelection? = nil) {
        guard !loading else { return }
        loading = true
        failure = nil
        let library = Self.library
        Task {
            defer { loading = false }
            do {
                let (pet, choice) = try await Task.detached(priority: .userInitiated) { () -> (PetSprite, PetSelection) in
                    if let existing {
                        switch existing {
                        case .builtIn(let builtIn): return (try PetSprite(builtIn: builtIn), existing)
                        case .imported: return (PetSprite(imported: try PetPackage(from: url)), existing)
                        }
                    }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let pet = try PetPackage(from: url)
                    return (PetSprite(imported: pet), .imported(try pet.install(in: library)))
                }.value
                // Keep the previous selection and animation intact until the new package is ready.
                sprite = pet
                selected = choice
                failure = nil
                if existing == nil, case .imported(let id) = choice {
                    libraryRevision += 1
                    installed.removeAll { $0.id == id }
                    installed.append((id, pet.name))
                    installed.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    enabled = true
                } else {
                    onChange?()
                }
            } catch {
                if let existing { failure = .unavailable(existing) }
                else { failure = .file(error as? PetError ?? .package) }
            }
        }
    }

    func removeCopy(_ id: UUID) {
        guard !loading, installed.contains(where: { $0.id == id }) else { return }
        let choice = PetSelection.imported(id)
        do {
            try FileManager.default.trashItem(at: choice.resourceURL, resultingItemURL: nil)
            libraryRevision += 1
            installed.removeAll { $0.id == id }
            failure = nil
            if selected == choice {
                selected = .makkuro
                sprite = nil
                onChange?()
                loadIfNeeded()
            }
        } catch { failure = .file(.storage) }
    }
}
