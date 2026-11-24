import Foundation
import LatchkeeSecurity

/// Lightweight record for a registered KeePass database.
///
/// Persisted to `UserDefaults` so the user can switch between databases
/// without re-picking the file each time. Security-scoped bookmarks are
/// owned by `BookmarkManager`; this layer only tracks identity and metadata.
struct DatabaseInfo: Identifiable, Hashable, Codable {
    let id: UUID
    /// User-facing display name (defaults to the file's last path component).
    var name: String
    /// File URL as a string (bookmarked separately by `BookmarkManager`).
    var urlString: String
    var dateAdded: Date
    var lastOpened: Date?

    var url: URL? { URL(string: urlString) }

    init(id: UUID = UUID(),
         name: String,
         url: URL,
         dateAdded: Date = .now,
         lastOpened: Date? = nil) {
        self.id = id
        self.name = name
        self.urlString = url.absoluteString
        self.dateAdded = dateAdded
        self.lastOpened = lastOpened
    }
}

/// Key under which the registered-database list is stored in UserDefaults.
private let databaseListKey = "io.github.ram-govi.latchkee.registeredDatabases"
private let activeDatabaseKey = "io.github.ram-govi.latchkee.activeDatabaseID"

/// Tracks the user's registered databases and which one is active.
///
/// One database is active at a time; `VaultModel` drives the unlocked session
/// for the active database. Switching databases locks the current vault and
/// loads the selected one.
@MainActor
@Observable
final class DatabaseManager {
    var databases: [DatabaseInfo] = []
    var activeDatabaseID: UUID?

    var activeDatabase: DatabaseInfo? {
        databases.first { $0.id == activeDatabaseID }
    }

    var hasMultiple: Bool { databases.count > 1 }

    private let defaults = UserDefaults.standard
    private let bookmarks = BookmarkManager()

    init() {
        load()
        // If no active database is recorded but one exists, activate it.
        if activeDatabaseID == nil, let first = databases.first {
            activeDatabaseID = first.id
            saveActive()
        }
    }

    // MARK: - Registration

    /// Registers a newly opened database without changing `activeDatabaseID`
    /// (callers should switch via `VaultModel.switchToDatabase(_:)`).
    @discardableResult
    func register(url: URL, name: String? = nil) -> DatabaseInfo {
        if let existing = databases.first(where: { $0.url == url }) {
            var updated = existing
            updated.name = name ?? existing.name
            updated.lastOpened = .now
            if let index = databases.firstIndex(where: { $0.id == existing.id }) {
                databases[index] = updated
            }
            save()
            return updated
        }

        let info = DatabaseInfo(
            name: name ?? url.deletingPathExtension().lastPathComponent,
            url: url,
            lastOpened: .now
        )
        databases.append(info)
        save()
        return info
    }

    /// Removes a database from the list (does not delete the file).
    func remove(_ id: UUID) {
        databases.removeAll { $0.id == id }
        if activeDatabaseID == id {
            activeDatabaseID = databases.first?.id
        }
        save()
        saveActive()
    }

    /// Sets the active database without touching the vault session.
    func setActive(_ id: UUID) {
        guard databases.contains(where: { $0.id == id }) else { return }
        activeDatabaseID = id
        if let index = databases.firstIndex(where: { $0.id == id }) {
            databases[index].lastOpened = .now
        }
        save()
        saveActive()
    }

    /// Renames a registered database.
    func rename(_ id: UUID, to name: String) {
        guard let index = databases.firstIndex(where: { $0.id == id }),
              !name.isEmpty else { return }
        databases[index].name = name
        save()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = defaults.data(forKey: databaseListKey),
              let list = try? JSONDecoder().decode([DatabaseInfo].self, from: data) else { return }
        databases = list
        if let idData = defaults.data(forKey: activeDatabaseKey),
           let id = try? JSONDecoder().decode(UUID.self, from: idData) {
            activeDatabaseID = id
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(databases) {
            defaults.set(data, forKey: databaseListKey)
        }
    }

    private func saveActive() {
        guard let id = activeDatabaseID else {
            defaults.removeObject(forKey: activeDatabaseKey)
            return
        }
        if let data = try? JSONEncoder().encode(id) {
            defaults.set(data, forKey: activeDatabaseKey)
        }
    }
}
