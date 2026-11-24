import Foundation

/// A remembered database: its stable ID and the bookmark that reaches it.
public struct DatabaseRecord: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// Bookmark to the database file (local disks and cloud folders).
        case file
        /// Bookmark to the folder holding the database (network volumes, Decision 8).
        case folder
    }

    /// Assigned when the database is first opened and never changed, so Keychain
    /// items keyed by it survive saves and bookmark refreshes (design item 31).
    public let id: UUID
    public internal(set) var kind: Kind
    public internal(set) var bookmark: Data
    /// The database's file name; for a folder bookmark, its name inside the folder.
    public internal(set) var fileName: String
    /// Last known full path, used to recognise a database chosen again and for messages.
    public internal(set) var path: String
}

public enum BookmarkError: Error, Equatable, Sendable {
    /// The file or its volume can't be reached (for example, an NFS share that
    /// isn't mounted, or the file was deleted).
    case unavailable(path: String)
    case notRemembered
    case couldNotCreate(String)
}

/// Security-scoped access to a resolved database. Access ends when this is released.
public final class ScopedDatabaseURL: @unchecked Sendable {
    public let databaseID: UUID
    /// The database file.
    public let url: URL
    private let scopedRoot: URL
    private let accessing: Bool

    init(databaseID: UUID, url: URL, scopedRoot: URL, accessing: Bool) {
        self.databaseID = databaseID
        self.url = url
        self.scopedRoot = scopedRoot
        self.accessing = accessing
    }

    deinit {
        if accessing { scopedRoot.stopAccessingSecurityScopedResource() }
    }
}

/// Remembers databases across launches with security-scoped bookmarks, keyed by
/// a stable database ID (design item 35).
///
/// Records live in `UserDefaults`. A stale bookmark (file moved or renamed on the
/// same volume) is re-created on resolve. Saving in Phase 3 calls `refresh` after
/// each save, because replacing the file gives it a new identity.
public final class BookmarkManager: @unchecked Sendable {
    static let recordsKey = "databases"
    static let lastKey = "lastDatabaseID"

    private let defaults: UserDefaults
    private let securityScoped: Bool
    private let lock = NSLock()

    /// - Parameter securityScoped: false only in tests, which run outside the sandbox.
    public init(defaults: UserDefaults = .standard, securityScoped: Bool = true) {
        self.defaults = defaults
        self.securityScoped = securityScoped
    }

    // MARK: Records

    public var records: [DatabaseRecord] {
        lock.withLock { loadRecords() }
    }

    public var lastDatabaseID: UUID? {
        get { defaults.string(forKey: Self.lastKey).flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: Self.lastKey) }
    }

    public func record(for id: UUID) -> DatabaseRecord? {
        records.first { $0.id == id }
    }

    /// Returns the stable database ID for a remembered file URL, if any.
    public func id(for url: URL) -> UUID? {
        let canonical = url.canonicalFileURL.path
        return records.first { $0.path == canonical }?.id
    }

    /// Remembers a database the user just chose. Choosing the same path again keeps
    /// its ID and replaces the bookmark.
    ///
    /// - Parameter folderURL: a folder the user granted that contains `fileURL`;
    ///   pass it on network volumes (Decision 8). Otherwise the file is bookmarked.
    @discardableResult
    public func remember(fileURL: URL, folderURL: URL? = nil) throws(BookmarkError) -> DatabaseRecord {
        let fileURL = fileURL.canonicalFileURL
        let kind: DatabaseRecord.Kind
        let target: URL
        if let folderURL, fileURL.deletingLastPathComponent().path == folderURL.canonicalFileURL.path {
            kind = .folder
            target = folderURL
        } else {
            kind = .file
            target = fileURL
        }
        let bookmark = try makeBookmark(target)

        return lock.withLock {
            var all = loadRecords()
            let record: DatabaseRecord
            if let i = all.firstIndex(where: { $0.path == fileURL.path }) {
                all[i].kind = kind
                all[i].bookmark = bookmark
                all[i].fileName = fileURL.lastPathComponent
                record = all[i]
            } else {
                record = DatabaseRecord(id: UUID(), kind: kind, bookmark: bookmark,
                                        fileName: fileURL.lastPathComponent, path: fileURL.path)
                all.append(record)
            }
            saveRecords(all)
            return record
        }
    }

    public func forget(_ id: UUID) {
        lock.withLock {
            saveRecords(loadRecords().filter { $0.id != id })
        }
        if lastDatabaseID == id { lastDatabaseID = nil }
    }

    // MARK: Resolving

    /// Resolves a remembered database and starts security-scoped access.
    /// Network volumes are not mounted automatically; an unmounted share reports
    /// `.unavailable` so the app can say so instead of hanging.
    public func resolve(_ id: UUID) throws(BookmarkError) -> ScopedDatabaseURL {
        guard var record = record(for: id) else { throw .notRemembered }

        var isStale = false
        let root: URL
        do {
            root = try URL(resolvingBookmarkData: record.bookmark, options: resolveOptions,
                           relativeTo: nil, bookmarkDataIsStale: &isStale)
        } catch {
            throw .unavailable(path: record.path)
        }

        let accessing = securityScoped && root.startAccessingSecurityScopedResource()
        let fileURL = (record.kind == .folder ? root.appendingPathComponent(record.fileName) : root).canonicalFileURL
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            if accessing { root.stopAccessingSecurityScopedResource() }
            throw .unavailable(path: record.path)
        }

        if isStale || fileURL.path != record.path, let fresh = try? makeBookmark(root) {
            record.bookmark = fresh
            record.path = fileURL.path
            record.fileName = fileURL.lastPathComponent
            update(record)
        }
        return ScopedDatabaseURL(databaseID: id, url: fileURL, scopedRoot: root, accessing: accessing)
    }

    /// Re-creates the bookmark for an open database, for example after a save
    /// replaced the file. Call while access is still held.
    public func refresh(_ scoped: ScopedDatabaseURL) throws(BookmarkError) {
        guard var record = record(for: scoped.databaseID) else { throw .notRemembered }
        let target = record.kind == .folder ? scoped.url.deletingLastPathComponent() : scoped.url
        record.bookmark = try makeBookmark(target)
        record.path = scoped.url.path
        update(record)
    }

    // MARK: Private

    private var createOptions: URL.BookmarkCreationOptions {
        // Read-write, so saving can replace the file (Decision 5) or write next to
        // it in a granted network folder (Decision 8).
        securityScoped ? [.withSecurityScope] : []
    }

    private var resolveOptions: URL.BookmarkResolutionOptions {
        var options: URL.BookmarkResolutionOptions = [.withoutUI, .withoutMounting]
        if securityScoped { options.insert(.withSecurityScope) }
        return options
    }

    private func makeBookmark(_ url: URL) throws(BookmarkError) -> Data {
        do {
            return try url.bookmarkData(options: createOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            throw .couldNotCreate(error.localizedDescription)
        }
    }

    private func update(_ record: DatabaseRecord) {
        lock.withLock {
            var all = loadRecords()
            guard let i = all.firstIndex(where: { $0.id == record.id }) else { return }
            all[i] = record
            saveRecords(all)
        }
    }

    private func loadRecords() -> [DatabaseRecord] {
        guard let data = defaults.data(forKey: Self.recordsKey) else { return [] }
        return (try? PropertyListDecoder().decode([DatabaseRecord].self, from: data)) ?? []
    }

    private func saveRecords(_ records: [DatabaseRecord]) {
        if let data = try? PropertyListEncoder().encode(records) {
            defaults.set(data, forKey: Self.recordsKey)
        }
    }
}

extension URL {
    /// The path with symlinks resolved by `realpath(3)`, so `/var/...` and
    /// `/private/var/...` compare equal. Unchanged if the file doesn't exist.
    var canonicalFileURL: URL {
        guard let resolved = realpath(path, nil) else { return standardizedFileURL }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved))
    }

    /// False for network volumes such as NFS and SMB (Decision 8). Unknown counts as local.
    public var isOnLocalVolume: Bool {
        (try? resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) ?? true
    }
}
