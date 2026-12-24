// SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// A built-in is an ordinary pet folder. Its stable ID is also its directory name.
public enum BuiltInPet: String, CaseIterable, Sendable, Identifiable {
    case makkuro, marisa, mizutsune, faputa

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .makkuro: "Makkuro"
        case .marisa: "Marisa Kirisame"
        case .mizutsune: "Mizutsune"
        case .faputa: "Faputa"
        }
    }

    public var packageURL: URL {
        let bundle = Bundle.kotodama
        return (bundle.resourceURL ?? bundle.bundleURL).appending(path: "Pets", directoryHint: .isDirectory)
            .appending(path: id, directoryHint: .isDirectory)
    }
}

public enum PetSelection: Hashable, Sendable, Identifiable {
    case builtIn(BuiltInPet)
    case imported(UUID)

    public static let makkuro: Self = .builtIn(.makkuro)

    public var id: String {
        switch self {
        case .builtIn(let pet): "builtin." + pet.id
        case .imported(let uuid): "import." + uuid.uuidString
        }
    }

    // Existing app installs use the raw built-in slug, no key for Makkuro,
    // and a private library UUID for an imported copy.
    public init(storedValue: String?) {
        if let storedValue, let pet = BuiltInPet(rawValue: storedValue) {
            self = .builtIn(pet)
        } else if let storedValue, let id = UUID(uuidString: storedValue) {
            self = .imported(id)
        } else {
            self = .makkuro
        }
    }

    public var storedValue: String? {
        switch self {
        case .builtIn(.makkuro): nil
        case .builtIn(let pet): pet.rawValue
        case .imported(let id): id.uuidString
        }
    }
}
