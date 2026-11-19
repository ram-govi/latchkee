import AppKit
import Foundation
import LatchkeeCore
import LatchkeeModel
import LatchkeeSearch
import LatchkeeSecurity
import Observation
import OSLog
import UniformTypeIdentifiers

/// App state for Phase 1 (design item 39): choose a database, unlock it, browse
/// and search it read-only, and lock it again.
@MainActor
@Observable
final class VaultModel {
    enum State {
        case noDatabase
        /// The remembered database can't be reached (unmounted share, deleted file).
        case unavailable(path: String)
        case locked
        case unlocking
        case unlocked(Vault)
    }

    private(set) var state: State = .noDatabase
    private(set) var databaseURL: URL?
    /// Stable ID from `BookmarkManager`; nil if the bookmark couldn't be created.
    private(set) var databaseID: UUID?
    private(set) var errorMessage: String?

    // Browsing state (only meaningful while unlocked).
    private(set) var groups: [GroupItem] = []
    private(set) var results: [EntryReference] = []
    var selectedGroupID: UUID? { didSet { refreshResults() } }
    var selectedEntryID: UUID?
    var searchText = "" { didSet { refreshResults() } }
    /// Where a search looks. Searching covers every entry unless the user narrows
    /// it to the selected group; browsing without a query always shows the group.
    var searchScope: SearchScope = .allEntries { didSet { refreshResults() } }

    enum SearchScope: Hashable {
        case allEntries
        case selectedGroup
    }

    /// True while a query is filtering across all groups, so rows should say
    /// which group each entry is in.
    var isSearchingAllEntries: Bool {
        !searchText.isEmpty && (searchScope == .allEntries || selectedGroupID == nil)
    }

    var selectedGroupName: String? {
        func find(_ items: [GroupItem]) -> String? {
            for item in items {
                if item.id == selectedGroupID { return item.name }
                if let name = find(item.children ?? []) { return name }
            }
            return nil
        }
        return selectedGroupID == nil ? nil : find(groups)
    }

    let pasteboard = PasteboardService()
    private let bookmarks = BookmarkManager()
    private let keychain = KeychainManager()
    private let persistence = PersistenceService()
    private let log = Logger(subsystem: "io.github.ram-govi.latchkee", category: "unlock")
    /// Holds security-scoped access to the open database for as long as it's open.
    private var scopedDatabase: ScopedDatabaseURL?
    /// Kept while unlocked so Save can re-encrypt with the same key (Decision 9).
    private var key: CompositeKey?
    /// The file as loaded or last saved; Save refuses if it changed (CUJ 5).
    private(set) var fingerprint: FileFingerprint?
    /// Watches the open file for changes by other apps or computers (CUJ 5).
    private var monitor: FileChangeMonitor?
    /// The file on disk no longer matches what's loaded.
    private(set) var hasExternalChange = false
    /// Shown when the file changed on disk while there are unsaved edits.
    var showsConflictSheet = false
    /// Set by editing (next step); decides between the banner and the sheet.
    var hasUnsavedChanges = false
    @ObservationIgnored
    private lazy var autoLock = AutoLockService { [weak self] in self?.lock() }
    private var index: SearchIndex?
    private var entryIDsByGroup: [UUID: Set<UUID>] = [:]
    private var unlockTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?

    var isUnlocked: Bool {
        if case .unlocked = state { true } else { false }
    }

    var vault: Vault? {
        if case .unlocked(let vault) = state { vault } else { nil }
    }

    init() {
        reopenLastDatabase()
    }

    // MARK: Choosing and unlocking

    func chooseDatabase() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "kdbx") ?? .data]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a KeePass database"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        lock()
        errorMessage = nil
        let folderURL = url.isOnLocalVolume ? nil : Self.chooseFolderGrant(for: url)
        do {
            let record = try bookmarks.remember(fileURL: url, folderURL: folderURL)
            bookmarks.lastDatabaseID = record.id
            open(record.id)
        } catch {
            // Without a bookmark the panel's grant still covers this session;
            // the database just won't reopen on the next launch.
            scopedDatabase = nil
            databaseID = nil
            databaseURL = url
            state = .locked
        }
    }

    /// Network volumes (Decision 8): saving writes a temporary file next to the
    /// database, so the app needs its folder. Returns nil if the user declines;
    /// the database then opens but can't be saved in place.
    private static func chooseFolderGrant(for fileURL: URL) -> URL? {
        let folder = fileURL.deletingLastPathComponent()
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.prompt = "Grant Access"
        panel.message = "“\(fileURL.lastPathComponent)” is on a network volume. To save changes safely, Latchkee needs access to the folder “\(folder.lastPathComponent)” that holds it."
        guard panel.runModal() == .OK, let chosen = panel.url,
              chosen.standardizedFileURL.path == folder.standardizedFileURL.path else { return nil }
        return chosen
    }

    /// Reopens the database used last, ready to unlock (Phase 2, design item 35).
    func reopenLastDatabase() {
        guard let id = bookmarks.lastDatabaseID else { return }
        open(id)
    }

    /// Tries the remembered database again, for example after mounting its volume.
    func retryUnavailable() {
        reopenLastDatabase()
    }

    private func open(_ id: UUID) {
        do {
            let scoped = try bookmarks.resolve(id)
            scopedDatabase = scoped
            databaseID = id
            databaseURL = scoped.url
            state = .locked
        } catch .unavailable(let path) {
            scopedDatabase = nil
            databaseID = id
            databaseURL = URL(fileURLWithPath: path)
            state = .unavailable(path: path)
        } catch {
            bookmarks.forget(id)
            scopedDatabase = nil
            databaseID = nil
            databaseURL = nil
            state = .noDatabase
        }
    }

    func chooseKeyFile() -> URL? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.message = "Choose the key file for this database"
        return panel.runModal() == .OK ? panel.url : nil
    }

    // MARK: Touch ID

    /// Touch ID can be turned on for this database (shown as a toggle when unlocking).
    var canEnrollTouchID: Bool {
        databaseID != nil && BiometricService.isAvailable
    }

    /// A Touch ID key is saved for this database.
    var isTouchIDEnrolled: Bool {
        databaseID.map(TouchIDEnrollment.isEnrolled) ?? false
    }

    /// Unlocks with the key saved behind Touch ID: one system prompt, then the
    /// normal key derivation (design items 31, 32).
    func unlockWithTouchID() {
        guard case .locked = state, let databaseID, isTouchIDEnrolled else { return }
        let name = databaseURL?.lastPathComponent ?? "the database"
        let keychain = keychain
        run(enrollTouchID: false, usingTouchID: true) {
            let saved = try await keychain.load(for: databaseID, reason: "unlock \(name)")
            return try CompositeKey(compositeHash: saved)
        }
    }

    // MARK: Unlocking

    /// - Parameters:
    ///   - password: nil means "no password" (keyfile-only database).
    ///   - enrollTouchID: save the key behind Touch ID once it has opened the database.
    func unlock(password: String?, keyFileURL: URL?, enrollTouchID: Bool = false) {
        guard case .locked = state else { return }
        run(enrollTouchID: enrollTouchID, usingTouchID: false) {
            let keyFile = try keyFileURL.map(Self.read)
            return try CompositeKey(password: password, keyFile: keyFile)
        }
    }

    private func run(enrollTouchID: Bool, usingTouchID: Bool,
                     makeKey: @escaping @Sendable () async throws -> CompositeKey) {
        guard let databaseURL else { return }
        errorMessage = nil
        state = .unlocking
        unlockTask = Task {
            do {
                let data = try Self.read(databaseURL)
                let key = try await makeKey()
                let document = try await KDBX4Reader.open(data: data, key: key)
                try Task.checkCancellation()
                if enrollTouchID { saveTouchIDKey(key) }
                self.key = key
                let fingerprint = FileFingerprint(data: data, url: databaseURL)
                self.fingerprint = fingerprint
                startMonitoring(databaseURL, fingerprint)
                await install(Vault(document: document))
            } catch let error as KeychainError {
                let fallback = BiometricService.fallback(for: error)
                if fallback.forgetsKey { forgetTouchIDKey() }
                errorMessage = fallback.message
                state = .locked
            } catch let error as KDBXError where error == .cancelled {
                state = .locked
            } catch is CancellationError {
                state = .locked
            } catch let error as KDBXError where usingTouchID && error == .wrongCredentials {
                // The master password was changed elsewhere; the saved key is stale.
                forgetTouchIDKey()
                errorMessage = "The key saved for Touch ID no longer opens this database. Its password may have changed. Enter the master password to turn Touch ID on again."
                state = .locked
            } catch let error as KDBXError {
                errorMessage = error.userMessage
                state = .locked
            } catch {
                errorMessage = "The file could not be read (\(error.localizedDescription))."
                state = .locked
            }
            unlockTask = nil
        }
    }

    private func saveTouchIDKey(_ key: CompositeKey) {
        guard let databaseID else { return }
        do {
            try keychain.store(key.compositeHash(), for: databaseID)
            TouchIDEnrollment.setEnrolled(true, for: databaseID)
        } catch {
            // Unlocking still succeeds; Touch ID just stays off.
            log.error("Saving the Touch ID key failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func forgetTouchIDKey() {
        guard let databaseID else { return }
        keychain.remove(for: databaseID)
        TouchIDEnrollment.setEnrolled(false, for: databaseID)
    }

    func cancelUnlock() {
        unlockTask?.cancel()
    }

    /// - Parameter keepingSelection: after a save, keep the user's place.
    private func install(_ vault: Vault, keepingSelection: Bool = false) async {
        let index = SearchIndex(vault: vault)
        await self.index?.clear()
        self.index = index
        groups = GroupItem.tree(from: vault)
        entryIDsByGroup = GroupItem.entryIDsByGroup(vault)
        if !keepingSelection {
            selectedGroupID = nil
            selectedEntryID = nil
            searchText = ""
        }
        state = .unlocked(vault)
        autoLock.start()
        refreshResults()
    }

    // MARK: Locking

    /// Drops the vault, the search index, and all derived lists (CUJ 4, Phase 1 part).
    func lock() {
        autoLock.stop()
        pasteboard.clearIfOurs()
        unlockTask?.cancel()
        searchTask?.cancel()
        if let index { Task { await index.clear() } }
        index = nil
        key = nil
        fingerprint = nil
        monitor?.stop()
        monitor = nil
        hasExternalChange = false
        showsConflictSheet = false
        hasUnsavedChanges = false
        groups = []
        results = []
        entryIDsByGroup = [:]
        selectedEntryID = nil
        selectedGroupID = nil
        searchText = ""
        searchScope = .allEntries
        if case .unavailable = state { return }
        if databaseURL != nil { state = .locked }
    }

    // MARK: Saving

    /// Writes `document` to the open database (Write Safety steps 2–9) and makes
    /// it the current vault. Throws `SaveError`; `.changedOnDisk` means another
    /// app or computer wrote the file since it was loaded.
    func save(_ document: KDBX4Document) async throws {
        guard isUnlocked, let key, let fingerprint, let databaseURL else { return }
        let data = try await KDBX4Writer.serialize(document, key: key)
        let backupKey = databaseID?.uuidString ?? databaseURL.lastPathComponent
        let persistence = persistence
        let saved: FileFingerprint
        do {
            saved = try await Task.detached {
                try persistence.save(data, to: databaseURL, expected: fingerprint, backupKey: backupKey)
            }.value
        } catch SaveError.changedOnDisk {
            externalChangeDetected()
            throw SaveError.changedOnDisk
        }
        self.fingerprint = saved
        monitor?.update(saved)
        hasExternalChange = false
        hasUnsavedChanges = false
        if let scopedDatabase {
            // The swap made a new file; a bookmark to the old one would go stale (step 8).
            do {
                try bookmarks.refresh(scopedDatabase)
            } catch {
                log.error("Refreshing the bookmark after saving failed: \(String(describing: error), privacy: .public)")
            }
        }
        await install(Vault(document: document), keepingSelection: true)
    }

    // MARK: Outside changes

    private func startMonitoring(_ url: URL, _ fingerprint: FileFingerprint) {
        monitor?.stop()
        monitor = FileChangeMonitor(url: url, fingerprint: fingerprint) { [weak self] in
            self?.externalChangeDetected()
        }
    }

    /// No unsaved edits: show the banner. Unsaved edits: block with the
    /// conflict sheet, so nothing overwrites the other change (CUJ 5).
    private func externalChangeDetected() {
        guard isUnlocked else { return }
        hasExternalChange = true
        if hasUnsavedChanges { showsConflictSheet = true }
    }

    func clearError() {
        errorMessage = nil
    }

    /// Hides the banner. Saving still refuses, and shows it again, until the
    /// database is reloaded.
    func dismissExternalChange() {
        hasExternalChange = false
    }

    /// Reads the file again with the key already in memory, discarding unsaved
    /// edits. If the key no longer opens it (the password was changed
    /// elsewhere), the database locks so the user can enter the new one.
    func reloadFromDisk() async {
        guard isUnlocked, let key, let databaseURL else { return }
        showsConflictSheet = false
        do {
            let data = try await Task.detached { try Self.read(databaseURL) }.value
            let document = try await KDBX4Reader.open(data: data, key: key)
            let fingerprint = FileFingerprint(data: data, url: databaseURL)
            self.fingerprint = fingerprint
            monitor?.acknowledge(fingerprint)
            hasExternalChange = false
            hasUnsavedChanges = false
            await install(Vault(document: document), keepingSelection: true)
        } catch let error as KDBXError where error == .wrongCredentials {
            lock()
            errorMessage = "The database's password was changed elsewhere. Enter the new password to open it."
        } catch let error as KDBXError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = "The file could not be read (\(error.localizedDescription))."
        }
    }

    /// Writes the loaded database to a new file the user picks, leaving the
    /// changed original alone (CUJ 5, Decision 5's fallback).
    func saveCopy() async {
        guard let vault, let key else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "kdbx") ?? .data]
        let name = databaseURL?.deletingPathExtension().lastPathComponent ?? "Database"
        panel.nameFieldStringValue = "\(name) (Copy).kdbx"
        panel.message = "Save a copy of the database as it is open in Latchkee."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        showsConflictSheet = false
        do {
            let data = try await KDBX4Writer.serialize(vault.document, key: key)
            let persistence = persistence
            try await Task.detached { try persistence.saveCopy(data, to: url) }.value
        } catch let error as SaveError {
            errorMessage = error.userMessage
        } catch let error as KDBXError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Copying

    var selectedEntry: Entry? {
        selectedEntryID.flatMap { vault?.entry(id: $0) }
    }

    var canCopyUserName: Bool { selectedEntry.map { !$0.userName.isEmpty } ?? false }
    var canCopyPassword: Bool { (selectedEntry?.password?.count ?? 0) > 0 }

    /// Copy Username (⌘B): plain text, not concealed.
    func copyUserName() {
        guard let entry = selectedEntry, !entry.userName.isEmpty else { return }
        pasteboard.copyPlain(entry.userName)
    }

    /// Copy Password (⇧⌘C): concealed, this Mac only, cleared after 30 seconds.
    func copyPassword() {
        guard let secret = selectedEntry?.password, secret.count > 0 else { return }
        pasteboard.copySecret(secret)
    }

    /// Copy actions for the command bar, which has its own selection.
    func copyPassword(of id: UUID) {
        guard let secret = vault?.entry(id: id)?.password, secret.count > 0 else { return }
        pasteboard.copySecret(secret)
    }

    func copyUserName(of id: UUID) {
        guard let name = vault?.entry(id: id)?.userName, !name.isEmpty else { return }
        pasteboard.copyPlain(name)
    }

    // MARK: Searching

    /// Top matches for the command bar, independent of the main window's search
    /// text and group filter.
    func quickSearch(_ query: String, limit: Int = 8) async -> [EntryReference] {
        guard let index else { return [] }
        return await index.search(query, limit: limit).map(\.reference)
    }

    private func refreshResults() {
        guard let index else { return }
        let query = searchText
        let filtersByGroup = searchText.isEmpty || searchScope == .selectedGroup
        let allowed = filtersByGroup ? selectedGroupID.flatMap { entryIDsByGroup[$0] } : nil
        searchTask?.cancel()
        searchTask = Task {
            let found = await index.search(query)
            guard !Task.isCancelled else { return }
            results = found.map(\.reference).filter { allowed?.contains($0.id) ?? true }
        }
    }

    // MARK: Files

    private nonisolated static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }
}

/// Sidebar group, with children for the outline.
struct GroupItem: Identifiable, Hashable {
    let id: UUID
    let name: String
    let iconID: Int?
    let isRecycleBin: Bool
    var children: [GroupItem]?

    static func tree(from vault: Vault) -> [GroupItem] {
        guard let root = vault.rootGroup else { return [] }
        func build(_ group: Group) -> GroupItem? {
            guard let id = group.id else { return nil }
            let kids = group.groups.compactMap(build)
            return GroupItem(id: id, name: group.name, iconID: group.iconID,
                             isRecycleBin: id == vault.recycleBinID, children: kids.isEmpty ? nil : kids)
        }
        // The root group is "All Entries"; list its children as the top level so the
        // sidebar keeps to two levels where it can.
        return build(root)?.children ?? []
    }

    /// For each group, the IDs of entries in it and all its subgroups.
    static func entryIDsByGroup(_ vault: Vault) -> [UUID: Set<UUID>] {
        var map: [UUID: Set<UUID>] = [:]
        @discardableResult
        func walk(_ group: Group) -> Set<UUID> {
            var ids = Set(group.entries.compactMap(\.id))
            for child in group.groups { ids.formUnion(walk(child)) }
            if let id = group.id { map[id] = ids }
            return ids
        }
        if let root = vault.rootGroup { walk(root) }
        return map
    }
}
