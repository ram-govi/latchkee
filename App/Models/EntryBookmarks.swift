import Foundation
import SwiftUI

/// Highlight colors for local per-database entry bookmarks.
enum BookmarkColor: String, CaseIterable, Codable, Hashable, Identifiable {
    case amber
    case blue
    case green
    case pink
    case purple

    var id: String { rawValue }

    var label: String {
        switch self {
        case .amber: "Amber"
        case .blue: "Blue"
        case .green: "Green"
        case .pink: "Pink"
        case .purple: "Purple"
        }
    }

    var color: Color {
        switch self {
        case .amber: .orange
        case .blue: .blue
        case .green: .green
        case .pink: .pink
        case .purple: .purple
        }
    }
}

/// Persists local-only entry and folder bookmarks and highlight colors in
/// `UserDefaults`, keyed by database ID so they never modify the shared `.kdbx` file.
enum EntryBookmarkStore {
    private static let entryKeyPrefix = "LatchkeeEntryBookmarks."
    private static let groupKeyPrefix = "LatchkeeGroupBookmarks."

    private static func storageKey(prefix: String, for databaseID: UUID?) -> String {
        prefix + (databaseID?.uuidString ?? "default")
    }

    static func load(for databaseID: UUID?, defaults: UserDefaults = .standard) -> [UUID: BookmarkColor] {
        loadDictionary(forKey: storageKey(prefix: entryKeyPrefix, for: databaseID), defaults: defaults)
    }

    static func save(_ bookmarks: [UUID: BookmarkColor], for databaseID: UUID?, defaults: UserDefaults = .standard) {
        saveDictionary(bookmarks, forKey: storageKey(prefix: entryKeyPrefix, for: databaseID), defaults: defaults)
    }

    static func loadGroups(for databaseID: UUID?, defaults: UserDefaults = .standard) -> [UUID: BookmarkColor] {
        loadDictionary(forKey: storageKey(prefix: groupKeyPrefix, for: databaseID), defaults: defaults)
    }

    static func saveGroups(_ bookmarks: [UUID: BookmarkColor], for databaseID: UUID?, defaults: UserDefaults = .standard) {
        saveDictionary(bookmarks, forKey: storageKey(prefix: groupKeyPrefix, for: databaseID), defaults: defaults)
    }

    private static func loadDictionary(forKey key: String, defaults: UserDefaults) -> [UUID: BookmarkColor] {
        guard let raw = defaults.dictionary(forKey: key) as? [String: String] else {
            return [:]
        }
        var result: [UUID: BookmarkColor] = [:]
        for (idString, colorRaw) in raw {
            if let uuid = UUID(uuidString: idString), let color = BookmarkColor(rawValue: colorRaw) {
                result[uuid] = color
            }
        }
        return result
    }

    private static func saveDictionary(_ bookmarks: [UUID: BookmarkColor], forKey key: String, defaults: UserDefaults) {
        if bookmarks.isEmpty {
            defaults.removeObject(forKey: key)
            return
        }
        let encoded = Dictionary(uniqueKeysWithValues: bookmarks.map { ($0.key.uuidString, $0.value.rawValue) })
        defaults.set(encoded, forKey: key)
    }
}
