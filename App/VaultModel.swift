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
    /// Manages the user's registered databases and the active one.
    let databaseManager: DatabaseManager
    /// Stable ID from `BookmarkManager`; nil if the bookmark couldn't be created.
    private(set) var databaseID: UUID?
    private(set) var errorMessage: String?

    // Browsing state (only meaningful while unlocked).
    private(set) var groups: [GroupItem] = []
    private(set) var results: [EntryReference] = []
    var selectedGroupID: UUID? { didSet { refreshResults() } }
    var showsBookmarksOnly = false { didSet { refreshResults() } }
    private(set) var bookmarkedEntries: [UUID: BookmarkColor] = [:]
    private(set) var bookmarkedGroups: [UUID: BookmarkColor] = [:]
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
    /// Edits not yet written to disk (Decision 9). Decides between the banner
    /// and the conflict sheet, and whether closing asks to save.
    private(set) var hasUnsavedChanges = false
    /// The working copy of the tree; edits change it, Save writes it.
    private var editor: TreeEditor?
    /// The document as loaded or last saved, for Discard.
    private var savedDocument: KDBX4Document?
    /// The entry being edited or created; non-nil shows the editor sheet.
    var editingEntry: EntryForm?
    /// The group being edited or created; non-nil shows the group sheet.
    var editingGroup: GroupForm?
    /// A permanent delete or Empty Recycle Bin waiting for confirmation.
    var pendingGroupDeletion: GroupDeletion?
    /// When true, shows the database switcher sheet.
    var showingDatabaseSwitcher = false
    /// The item being dragged, so drop targets can tell whether they accept it.
    /// Replaced when the next drag starts and cleared by every drop.
    var draggingItem: VaultItemRef?
    private(set) var isSaving = false
    @ObservationIgnored
    private lazy var autoLock = AutoLockService { [weak self] in self?.autoLockFired() }
    private var index: SearchIndex?
    private var entryIDsByGroup: [UUID: Set<UUID>] = [:]
    private var unlockTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    /// In-memory sessions for all open/registered databases, keeping unlocked vaults,
    /// keys, and edit state preserved when switching tabs.
    private var sessions: [UUID: DatabaseSession] = [:]

    var isUnlocked: Bool {
        if case .unlocked = state { true } else { false }
    }

    var vault: Vault? {
        if case .unlocked(let vault) = state { vault } else { nil }
    }

    var totalEntryCount: Int {
        guard let rootID = vault?.rootGroup?.id else { return 0 }
        return entryIDsByGroup[rootID]?.count ?? 0
    }

    func entryCount(for groupID: UUID?) -> Int {
        guard let groupID else { return totalEntryCount }
        return entryIDsByGroup[groupID]?.count ?? 0
    }

    var bookmarkedEntryCount: Int {
        guard let rootID = vault?.rootGroup?.id,
              let allIDs = entryIDsByGroup[rootID] else { return 0 }
        return bookmarkedEntries.keys.filter { allIDs.contains($0) }.count
    }

    func selectAllEntries() {
        showsBookmarksOnly = false
        selectedGroupID = nil
    }

    func selectBookmarks() {
        selectedGroupID = nil
        showsBookmarksOnly = true
    }

    func selectGroup(_ id: UUID) {
        showsBookmarksOnly = false
        selectedGroupID = id
    }

    func isBookmarked(_ id: UUID) -> Bool {
        bookmarkedEntries[id] != nil
    }

    func bookmarkColor(for id: UUID) -> BookmarkColor? {
        bookmarkedEntries[id]
    }

    func toggleBookmark(_ id: UUID) {
        if bookmarkedEntries[id] != nil {
            setBookmark(id, color: nil)
        } else {
            setBookmark(id, color: .amber)
        }
    }

    func setBookmark(_ id: UUID, color: BookmarkColor?) {
        if let color {
            bookmarkedEntries[id] = color
        } else {
            bookmarkedEntries.removeValue(forKey: id)
        }
        EntryBookmarkStore.save(bookmarkedEntries, for: databaseID)
        if showsBookmarksOnly {
            refreshResults()
        }
    }

    var bookmarkedGroupItems: [GroupItem] {
        guard !bookmarkedGroups.isEmpty else { return [] }
        var result: [GroupItem] = []
        func collect(_ items: [GroupItem]) {
            for item in items {
                if bookmarkedGroups[item.id] != nil {
                    result.append(item)
                }
                if let children = item.children {
                    collect(children)
                }
            }
        }
        collect(groups)
        return result
    }

    func isGroupBookmarked(_ id: UUID) -> Bool {
        bookmarkedGroups[id] != nil
    }

    func groupBookmarkColor(for id: UUID) -> BookmarkColor? {
        bookmarkedGroups[id]
    }

    func toggleGroupBookmark(_ id: UUID) {
        if bookmarkedGroups[id] != nil {
            setGroupBookmark(id, color: nil)
        } else {
            setGroupBookmark(id, color: .amber)
        }
    }

    func setGroupBookmark(_ id: UUID, color: BookmarkColor?) {
        if let color {
            bookmarkedGroups[id] = color
        } else {
            bookmarkedGroups.removeValue(forKey: id)
        }
        EntryBookmarkStore.saveGroups(bookmarkedGroups, for: databaseID)
    }

    init(databaseManager: DatabaseManager = DatabaseManager()) {
        self.databaseManager = databaseManager
        // Keys an earlier build may have left in the login keychain weren't
        // bound to Touch ID; delete them. Without the entitlement, no Touch ID
        // key can exist, so forget any enrollments too.
        keychain.purgeLegacyItems()
        if !KeychainManager.isSupported { TouchIDEnrollment.removeAll() }
        reopenLastDatabase()
    }

    // MARK: Choosing and unlocking

    /// Shows the open panel to add or open a database.
    func chooseDatabase() {
        showOpenPanel()
    }

    private func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "kdbx") ?? .data]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a KeePass database"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        // Stash current database session before switching
        if let currentID = databaseManager.activeDatabaseID {
            saveCurrentStateToSession(currentID)
        }

        errorMessage = nil
        let folderURL = url.isOnLocalVolume ? nil : Self.chooseFolderGrant(for: url)
        do {
            let record = try bookmarks.remember(fileURL: url, folderURL: folderURL)
            bookmarks.lastDatabaseID = record.id
            let info = databaseManager.register(url: url)
            switchToDatabase(info.id)
        } catch {
            let info = databaseManager.register(url: url)
            switchToDatabase(info.id)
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

    /// Reopens the last used database, ready to unlock (Phase 2, design item 35).
    func reopenLastDatabase() {
        if let active = databaseManager.activeDatabase, let url = active.url {
            databaseURL = url
            let session = sessions[active.id] ?? DatabaseSession(id: active.id, databaseURL: url)
            sessions[active.id] = session
            if let bookmarkID = bookmarks.id(for: url) {
                databaseID = bookmarkID
                session.databaseID = bookmarkID
                open(bookmarkID)
                session.state = state
                session.scopedDatabase = scopedDatabase
                session.databaseURL = databaseURL
            } else {
                state = .locked
                session.state = .locked
            }
        }
    }

    /// Checks whether the specified database is currently unlocked in memory.
    func isDatabaseUnlocked(_ id: UUID) -> Bool {
        if id == databaseManager.activeDatabaseID {
            return isUnlocked
        }
        return sessions[id]?.isUnlocked ?? false
    }

    /// Checks whether the specified database has unsaved edits in memory.
    func hasUnsavedChanges(for id: UUID) -> Bool {
        if id == databaseManager.activeDatabaseID {
            return hasUnsavedChanges
        }
        return sessions[id]?.hasUnsavedChanges ?? false
    }

    /// Switches the active vault to another registered database. Preserves the
    /// current database session in memory (decrypted vault, key, edits, selection)
    /// so switching back does not require re-entering the password.
    func switchToDatabase(_ id: UUID) {
        guard databaseManager.databases.contains(where: { $0.id == id }) else { return }
        guard id != databaseManager.activeDatabaseID else { return }

        // 1. Stash active session state
        if let currentActiveID = databaseManager.activeDatabaseID {
            saveCurrentStateToSession(currentActiveID)
        }

        // 2. Set active in manager
        databaseManager.setActive(id)

        // 3. Restore or initialize session for target database
        restoreOrOpenSession(for: id)
    }

    private func restoreOrOpenSession(for id: UUID) {
        if let existing = sessions[id] {
            restoreSession(existing)
        } else {
            let session = DatabaseSession(id: id)
            sessions[id] = session
            if let active = databaseManager.activeDatabase, let url = active.url {
                session.databaseURL = url
                if let bookmarkID = bookmarks.id(for: url) {
                    session.databaseID = bookmarkID
                    openSession(session, bookmarkID: bookmarkID)
                } else {
                    session.state = .locked
                }
            }
            restoreSession(session)
        }
    }

    /// Closes a database from the open session list. Prompts to save unsaved edits first.
    func closeDatabase(_ id: UUID) {
        Task {
            if id == databaseManager.activeDatabaseID {
                guard await resolveUnsavedChanges() else { return }
            } else if let session = sessions[id], session.hasUnsavedChanges {
                switchToDatabase(id)
                guard await resolveUnsavedChanges() else { return }
            }

            if let session = sessions.removeValue(forKey: id) {
                session.monitor?.stop()
                if let index = session.index {
                    Task { await index.clear() }
                }
            }

            let wasActive = (id == databaseManager.activeDatabaseID)
            databaseManager.remove(id)

            if wasActive {
                if let next = databaseManager.activeDatabaseID {
                    restoreOrOpenSession(for: next)
                } else {
                    lock()
                    state = .noDatabase
                    databaseID = nil
                    databaseURL = nil
                }
            }
        }
    }

    /// Tries the remembered database again, for example after mounting its volume.
    func retryUnavailable() {
        reopenLastDatabase()
    }

    private func openSession(_ session: DatabaseSession, bookmarkID: UUID) {
        do {
            let scoped = try bookmarks.resolve(bookmarkID)
            session.scopedDatabase = scoped
            session.databaseID = bookmarkID
            session.databaseURL = scoped.url
            session.state = .locked
        } catch .unavailable(let path) {
            session.scopedDatabase = nil
            session.databaseID = bookmarkID
            session.databaseURL = URL(fileURLWithPath: path)
            session.state = .unavailable(path: path)
        } catch {
            bookmarks.forget(bookmarkID)
            session.scopedDatabase = nil
            session.databaseID = nil
            session.databaseURL = nil
            session.state = .noDatabase
        }
    }

    private func saveCurrentStateToSession(_ id: UUID) {
        let session = sessions[id] ?? DatabaseSession(id: id)
        session.databaseID = databaseID
        session.databaseURL = databaseURL
        session.state = state
        session.scopedDatabase = scopedDatabase
        session.key = key
        session.fingerprint = fingerprint
        session.monitor = monitor
        session.hasExternalChange = hasExternalChange
        session.showsConflictSheet = showsConflictSheet
        session.hasUnsavedChanges = hasUnsavedChanges
        session.editor = editor
        session.savedDocument = savedDocument
        session.index = index
        session.entryIDsByGroup = entryIDsByGroup
        session.groups = groups
        session.results = results
        session.selectedGroupID = selectedGroupID
        session.showsBookmarksOnly = showsBookmarksOnly
        session.bookmarkedEntries = bookmarkedEntries
        session.bookmarkedGroups = bookmarkedGroups
        session.selectedEntryID = selectedEntryID
        session.searchText = searchText
        session.searchScope = searchScope
        session.editingEntry = editingEntry
        session.editingGroup = editingGroup
        session.pendingGroupDeletion = pendingGroupDeletion
        session.errorMessage = errorMessage
        sessions[id] = session
    }

    private func restoreSession(_ session: DatabaseSession) {
        databaseID = session.databaseID
        databaseURL = session.databaseURL
        state = session.state
        scopedDatabase = session.scopedDatabase
        key = session.key
        fingerprint = session.fingerprint
        monitor = session.monitor
        hasExternalChange = session.hasExternalChange
        showsConflictSheet = session.showsConflictSheet
        hasUnsavedChanges = session.hasUnsavedChanges
        editor = session.editor
        savedDocument = session.savedDocument
        index = session.index
        entryIDsByGroup = session.entryIDsByGroup
        groups = session.groups
        results = session.results
        selectedGroupID = session.selectedGroupID
        showsBookmarksOnly = session.showsBookmarksOnly
        bookmarkedEntries = session.bookmarkedEntries
        bookmarkedGroups = session.bookmarkedGroups
        selectedEntryID = session.selectedEntryID
        searchText = session.searchText
        searchScope = session.searchScope
        editingEntry = session.editingEntry
        editingGroup = session.editingGroup
        pendingGroupDeletion = session.pendingGroupDeletion
        errorMessage = session.errorMessage
        if case .unlocked = session.state {
            autoLock.start()
        }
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
        databaseID != nil && BiometricService.isAvailable && KeychainManager.isSupported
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

    /// Makes `vault` the open, saved state: the editor starts from it and there
    /// are no unsaved edits.
    /// - Parameter keepingSelection: after a save or reload, keep the user's place.
    private func install(_ vault: Vault, keepingSelection: Bool = false) async {
        savedDocument = vault.document
        editor = TreeEditor(document: vault.document)
        hasUnsavedChanges = false
        await rebuild(vault, keepingSelection: keepingSelection)
        if let activeID = databaseManager.activeDatabaseID {
            saveCurrentStateToSession(activeID)
        }
    }

    /// Rebuilds the lists and search index for `vault`.
    private func rebuild(_ vault: Vault, keepingSelection: Bool) async {
        let index = SearchIndex(vault: vault)
        await self.index?.clear()
        self.index = index
        groups = GroupItem.tree(from: vault)
        entryIDsByGroup = GroupItem.entryIDsByGroup(vault)
        if !keepingSelection {
            showsBookmarksOnly = false
            selectedGroupID = nil
            selectedEntryID = nil
            searchText = ""
        }
        bookmarkedEntries = EntryBookmarkStore.load(for: databaseID)
        bookmarkedGroups = EntryBookmarkStore.loadGroups(for: databaseID)
        state = .unlocked(vault)
        autoLock.start()
        refreshResults()
        // Decrypting and parsing peak at several times the vault's size; hand
        // the freed pages back now rather than whenever the system asks
        // (design item 57).
        malloc_zone_pressure_relief(nil, 0)
    }

    /// Copies a form's secret `String` into `SecureBytes` and wipes the
    /// intermediate array; the `String` itself can't be wiped.
    private static func secure(_ text: String) -> SecureBytes {
        var bytes = Array(text.utf8)
        return SecureBytes(consuming: &bytes)
    }

    // MARK: Locking

    /// Drops the vault, the search index, and all derived lists (CUJ 4, Phase 1 part).
    func lock() {
        if let activeID = databaseManager.activeDatabaseID, let session = sessions[activeID] {
            session.state = .locked
            session.key = nil
            session.fingerprint = nil
            session.editor = nil
            session.savedDocument = nil
            session.groups = []
            session.results = []
            session.entryIDsByGroup = [:]
            session.selectedEntryID = nil
            session.selectedGroupID = nil
            session.showsBookmarksOnly = false
            session.bookmarkedEntries = [:]
            session.bookmarkedGroups = [:]
            session.searchText = ""
            session.searchScope = .allEntries
            session.hasExternalChange = false
            session.showsConflictSheet = false
            session.hasUnsavedChanges = false
            session.monitor?.stop()
            session.monitor = nil
            if let idx = session.index { Task { await idx.clear() } }
            session.index = nil
        }
        autoLock.stop()
        pasteboard.clearIfOurs()
        unlockTask?.cancel()
        searchTask?.cancel()
        if let index { Task { await index.clear() } }
        index = nil
        key = nil
        fingerprint = nil
        editor = nil
        savedDocument = nil
        editingEntry = nil
        editingGroup = nil
        pendingGroupDeletion = nil
        draggingItem = nil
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
        showsBookmarksOnly = false
        bookmarkedEntries = [:]
        bookmarkedGroups = [:]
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

    // MARK: Editing (Phase 3)

    /// Where New Entry puts the entry: the selected group, or the root group
    /// when All Entries or the recycle bin is selected.
    private var groupForNewEntry: UUID? {
        guard let vault else { return nil }
        if let selectedGroupID, selectedGroupID != vault.recycleBinID { return selectedGroupID }
        return vault.rootGroup?.id
    }

    var canAddEntry: Bool { isUnlocked && groupForNewEntry != nil }
    var canEditSelectedEntry: Bool { selectedEntry?.id != nil }

    func beginNewEntry() {
        guard let groupID = groupForNewEntry else { return }
        editingEntry = EntryForm(newIn: groupID)
    }

    func beginEditingSelectedEntry() {
        guard let entry = selectedEntry else { return }
        editingEntry = EntryForm(entry)
    }

    /// Applies the editor sheet to the working copy (not to disk). Returns false
    /// if the entry or its group disappeared meanwhile (for example a reload).
    @discardableResult
    func commit(_ form: EntryForm) -> Bool {
        guard var editor else { return false }
        let secret = Self.secure(form.password)
        // Custom fields (Decision 16), in one updateEntry call so one form save
        // is one History version: removals, then renames, then values.
        let fieldValues: [(name: String, value: FieldValue)] = form.fields.map { row in
            (row.trimmedName, row.isProtected ? .protected(Self.secure(row.value)) : .text(row.value))
        }
        // Files added in the form go into the pool first; the entry then
        // references them in the same updateEntry call (Decision 13).
        let added: [(name: String, ref: Int)] = form.attachments.compactMap { row in
            row.pending.map { (row.name, editor.appendProtectedBinary($0)) }
        }
        let applyFields = { (changes: inout EntryChanges) throws(TreeEditError) in
            for name in form.removedAttachments { changes.removeAttachment(name) }
            for file in added { try changes.addAttachment(name: file.name, ref: file.ref) }
            for name in form.removedFields { changes.removeField(name) }
            for row in form.fields where row.isRenamed {
                if let original = row.originalName { try changes.renameField(original, to: row.trimmedName) }
            }
            for field in fieldValues { changes.setField(field.name, to: field.value) }
        }
        let id: UUID
        do {
            if let existing = form.entryID {
                try editor.updateEntry(existing) { (changes: inout EntryChanges) throws(TreeEditError) in
                    try applyFields(&changes)
                    changes.setField("Title", to: .text(form.title))
                    changes.setField("UserName", to: .text(form.userName))
                    changes.setField("Password", to: .protected(secret))
                    changes.setField("URL", to: .text(form.url))
                    changes.setField("Notes", to: .text(form.notes))
                    changes.setTags(form.tagList)
                }
                id = existing
            } else {
                id = try editor.addEntry(to: form.groupID, title: form.title, userName: form.userName,
                                         password: secret, url: form.url, notes: form.notes, tags: form.tagList,
                                         applyFields)
            }
        } catch .duplicateAttachmentName(let name) {
            errorMessage = "The entry already has an attachment named “\(name)”. Remove one of them and try again."
            return false
        } catch .invalidFieldName(let name) {
            // The form checks the same rules, so this means they disagree; keep
            // the sheet open so nothing typed is lost.
            errorMessage = "The field name “\(name)” can't be used. Field names must be unique in the entry and can't be Title, UserName, Password, URL, or Notes."
            return false
        } catch {
            errorMessage = "The entry couldn't be saved because it no longer exists. It may have been removed by a reload."
            editingEntry = nil
            return false
        }
        editingEntry = nil
        apply(editor, select: id)
        return true
    }

    /// Moves the selected entry to the recycle bin, or deletes it for good when
    /// it's already there or the bin is off.
    func deleteSelectedEntry() {
        guard var editor, let id = selectedEntry?.id else { return }
        do {
            try editor.deleteEntry(id)
        } catch {
            return
        }
        selectedEntryID = nil
        apply(editor, select: nil)
    }

    /// True when Delete removes the selected entry for good instead of moving it
    /// to the recycle bin (the bin is off, or the entry is anywhere inside it);
    /// the UI asks first.
    var deletingSelectedEntryIsPermanent: Bool {
        guard let editor, let id = selectedEntry?.id else { return false }
        return !editor.recycleBinEnabled || editor.isInRecycleBin(id)
    }

    // MARK: Attachments (Decision 14, CUJs 6 and 8)

    /// Add File… in the entry editor: an open panel for one or more files.
    func chooseAttachments() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "Choose files to attach. They are encrypted with the database."
        panel.prompt = "Attach"
        guard panel.runModal() == .OK else { return }
        addAttachments(panel.urls)
    }

    /// Reads each file into `SecureBytes` and adds it to the open form,
    /// renaming duplicates. Nothing reaches the tree until Done.
    func addAttachments(_ urls: [URL]) {
        guard editingEntry != nil else { return }
        editingEntry?.attachmentError = nil
        for url in urls {
            do {
                let bytes = try AttachmentFile.read(url)
                editingEntry?.addAttachment(named: url.lastPathComponent, bytes: bytes)
            } catch {
                editingEntry?.attachmentError = error.localizedDescription
            }
        }
    }

    /// Export…: writes one copy of the attachment to the file the user names,
    /// without `.atomic`, so no temporary file appears next to it (Decision 14).
    func exportAttachment(of entry: Entry, named name: String) {
        guard let content = entry.attachmentContent(named: name) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        panel.message = "The exported file is not encrypted."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data: Data = switch content {
        case .protected(let secret): secret.withUnsafeBytes { Data($0) }
        case .plain(let bytes): Data(bytes)
        }
        do {
            try data.write(to: url)
        } catch {
            errorMessage = "“\(name)” couldn't be exported (\(error.localizedDescription))."
        }
    }

    /// Copy in the inspector's text view: concealed, current Mac only,
    /// cleared after 15 seconds (Goal 5).
    func copyAttachmentText(_ content: InnerHeader.Binary.Content) {
        switch content {
        case .protected(let secret): pasteboard.copySecret(secret)
        case .plain(let bytes): pasteboard.copySecret(SecureBytes(copying: bytes))
        }
    }

    // MARK: Groups (Decision 15, CUJ 7)

    /// The group "All Entries" stands for.
    var rootGroupID: UUID? { vault?.rootGroup?.id }

    /// Where New Group puts a group: the selected group, or the root. Nil when
    /// that is inside the recycle bin.
    var groupForNewGroup: UUID? {
        guard let editor, let target = selectedGroupID ?? rootGroupID, !editor.isInRecycleBin(target) else {
            return nil
        }
        return target
    }

    var canAddGroup: Bool { isUnlocked && groupForNewGroup != nil }

    /// True when the group or entry is the recycle bin or anywhere inside it.
    func isInRecycleBin(_ id: UUID) -> Bool { editor?.isInRecycleBin(id) ?? false }
    var canEditSelectedGroup: Bool { selectedGroupID.flatMap { vault?.group(id: $0) } != nil }

    func beginNewGroup() {
        guard let parent = groupForNewGroup else { return }
        editingGroup = GroupForm(newIn: parent)
    }

    func beginEditingSelectedGroup() {
        guard let id = selectedGroupID, let group = vault?.group(id: id) else { return }
        editingGroup = GroupForm(group)
    }

    /// Applies the group sheet to the working copy.
    @discardableResult
    func commitGroup(_ form: GroupForm) -> Bool {
        guard var editor, form.canCommit else { return false }
        let name = form.name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if let id = form.groupID {
                try editor.updateGroup(id, name: name, notes: form.notes, iconID: form.iconID)
            } else {
                let id = try editor.addGroup(to: form.parentID, name: name)
                try editor.updateGroup(id, name: name, notes: form.notes, iconID: form.iconID)
            }
        } catch {
            errorMessage = Self.message(for: error)
            editingGroup = nil
            return false
        }
        editingGroup = nil
        apply(editor, select: nil)
        return true
    }

    /// Delete Group is offered for every group except the root, the recycle
    /// bin, and a group that contains the bin.
    func canDeleteGroup(_ id: UUID) -> Bool {
        guard let editor, let root = rootGroupID, id != root else { return false }
        guard let binID = vault?.recycleBinID else { return true }
        return id != binID && !editor.isInside(binID, group: id)
    }

    var canDeleteSelectedGroup: Bool { selectedGroupID.map(canDeleteGroup) ?? false }

    /// Deletes a group: into the recycle bin at once, or, when that delete is
    /// permanent, after the user confirms (`pendingGroupDeletion`).
    func requestDeleteGroup(_ id: UUID) {
        guard let editor, canDeleteGroup(id) else { return }
        if editor.recycleBinEnabled && !editor.isInRecycleBin(id) {
            deleteGroup(id)
        } else {
            let counts = editor.deletionCounts(of: id)
            pendingGroupDeletion = GroupDeletion(kind: .group(id), groups: counts.groups, entries: counts.entries)
        }
    }

    var canEmptyRecycleBin: Bool {
        guard let binID = vault?.recycleBinID, let bin = vault?.group(id: binID) else { return false }
        return !bin.groups.isEmpty || !bin.entries.isEmpty
    }

    func requestEmptyRecycleBin() {
        guard let editor, canEmptyRecycleBin, let binID = vault?.recycleBinID else { return }
        let counts = editor.deletionCounts(of: binID)
        pendingGroupDeletion = GroupDeletion(kind: .recycleBin, groups: counts.groups, entries: counts.entries)
    }

    /// Runs a confirmed permanent delete.
    func confirmGroupDeletion(_ deletion: GroupDeletion) {
        pendingGroupDeletion = nil
        switch deletion.kind {
        case .group(let id): deleteGroup(id)
        case .recycleBin: perform { (editor: inout TreeEditor) throws(TreeEditError) in try editor.emptyRecycleBin() }
        }
    }

    private func deleteGroup(_ id: UUID) {
        if selectedGroupID == id { selectedGroupID = nil }
        perform { (editor: inout TreeEditor) throws(TreeEditError) in try editor.deleteGroup(id) }
    }

    // MARK: Drag and drop

    /// Called when a drag starts; returns the payload.
    func beginDrag(_ item: VaultItemRef) -> VaultItemRef {
        draggingItem = item
        return item
    }

    /// Whether the item being dragged can be dropped on a sidebar group (nil
    /// is "All Entries", the root). Dropping on the recycle bin or a group
    /// inside it deletes the item, so items already in the bin can't go there.
    func canDrop(on groupID: UUID?) -> Bool {
        guard let item = draggingItem else { return false }
        return canMove(item, to: groupID)
    }

    func canMove(_ item: VaultItemRef, to groupID: UUID?) -> Bool {
        guard let editor, let vault, let target = groupID ?? rootGroupID else { return false }
        let targetInBin = editor.isInRecycleBin(target)
        switch item {
        case .entry(let id):
            guard let parent = vault.parentGroupID(of: id), parent != target else { return false }
            return !(targetInBin && editor.isInRecycleBin(id))
        case .group(let id):
            // The root and the bin never move; a group containing the bin may
            // move but not be deleted, which a drop on the bin would do.
            guard id != rootGroupID, id != vault.recycleBinID else { return false }
            guard vault.parentGroupID(of: id) != target, !editor.isInside(target, group: id) else { return false }
            if targetInBin { return canDeleteGroup(id) && !editor.isInRecycleBin(id) }
            return true
        }
    }

    /// Moves a dragged item; onto the recycle bin or a group inside it, deletes it.
    func moveItem(_ item: VaultItemRef, to groupID: UUID?) {
        draggingItem = nil
        guard canMove(item, to: groupID), let editor, let target = groupID ?? rootGroupID else { return }
        let deletes = editor.isInRecycleBin(target)
        perform { (editor: inout TreeEditor) throws(TreeEditError) in
            switch (item, deletes) {
            case (.entry(let id), true): try editor.deleteEntry(id)
            case (.entry(let id), false): try editor.moveEntry(id, to: target)
            case (.group(let id), true): try editor.deleteGroup(id)
            case (.group(let id), false): try editor.moveGroup(id, to: target)
            }
        }
    }

    /// Runs one tree edit on the working copy and shows its error, if any.
    private func perform(_ edit: (inout TreeEditor) throws(TreeEditError) -> Void) {
        guard var editor else { return }
        do {
            try edit(&editor)
        } catch {
            errorMessage = Self.message(for: error)
            return
        }
        apply(editor, select: selectedEntryID)
    }

    static func message(for error: TreeEditError) -> String {
        switch error {
        case .invalidMove: "That group can't be moved there."
        case .cannotDelete: "That group can't be deleted."
        case .invalidFieldName(let name):
            "The field name “\(name)” can't be used. Field names must be unique in the entry and can't be Title, UserName, Password, URL, or Notes."
        case .duplicateAttachmentName(let name):
            "The entry already has an attachment named “\(name)”."
        case .entryNotFound, .groupNotFound, .missingRootGroup:
            "The change couldn't be made because the item no longer exists. It may have been removed by a reload."
        }
    }

    private func apply(_ editor: TreeEditor, select id: UUID?) {
        self.editor = editor
        hasUnsavedChanges = true
        let vault = editor.vault
        Task {
            await rebuild(vault, keepingSelection: true)
            if let id { selectedEntryID = id }
        }
    }

    /// Save (⌘S). Returns false if nothing was written; the reason is shown
    /// unless `quietly` (auto-lock reports it its own way).
    @discardableResult
    func saveChanges(quietly: Bool = false) async -> Bool {
        guard let editor, hasUnsavedChanges, !isSaving else { return !hasUnsavedChanges }
        isSaving = true
        defer { isSaving = false }
        do {
            try await save(editor.document)
            return true
        } catch SaveError.changedOnDisk {
            // The banner or conflict sheet is already showing.
            return false
        } catch let error as SaveError {
            if !quietly { errorMessage = error.userMessage }
            return false
        } catch let error as KDBXError {
            if !quietly { errorMessage = error.userMessage }
            return false
        } catch {
            if !quietly { errorMessage = error.localizedDescription }
            return false
        }
    }

    /// Revert to the last saved state.
    func discardChanges() {
        guard let savedDocument else { return }
        editingEntry = nil
        Task { await install(Vault(document: savedDocument), keepingSelection: true) }
    }

    /// Asks "Save / Don't Save / Cancel" when there are unsaved edits (Decision 9).
    /// - Returns: true when the caller may go on (saved or discarded).
    func resolveUnsavedChanges() async -> Bool {
        if editingEntry != nil || editingGroup != nil {
            // An open editor sheet counts as an edit the user hasn't finished.
            NSSound.beep()
            return false
        }
        guard hasUnsavedChanges else { return true }
        let alert = NSAlert()
        let name = databaseURL?.lastPathComponent ?? "the database"
        alert.messageText = "Do you want to save the changes to “\(name)”?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let dontSave = alert.addButton(withTitle: "Don't Save")
        dontSave.hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return await saveChanges()
        case .alertThirdButtonReturn:
            hasUnsavedChanges = false
            return true
        default:
            return false
        }
    }

    /// Lock (⌘L) from the menu or toolbar: asks about unsaved edits first.
    func requestLock() {
        Task {
            guard await resolveUnsavedChanges() else { return }
            lock()
        }
    }

    /// Locks all open database sessions in memory.
    func lockAll() {
        for (_, session) in sessions {
            session.state = .locked
            session.key = nil
            session.fingerprint = nil
            session.editor = nil
            session.savedDocument = nil
            session.groups = []
            session.results = []
            session.entryIDsByGroup = [:]
            session.selectedEntryID = nil
            session.selectedGroupID = nil
            session.showsBookmarksOnly = false
            session.bookmarkedEntries = [:]
            session.bookmarkedGroups = [:]
            session.searchText = ""
            session.searchScope = .allEntries
            session.hasExternalChange = false
            session.showsConflictSheet = false
            session.hasUnsavedChanges = false
            session.monitor?.stop()
            session.monitor = nil
            if let idx = session.index { Task { await idx.clear() } }
            session.index = nil
        }
        lock()
    }

    /// Auto-lock can't ask, so it saves first. If that fails (for example the
    /// file changed on disk), the edits go to a recovery copy, so nothing is lost
    /// and nothing is overwritten, and then it locks all databases.
    private func autoLockFired() {
        guard isUnlocked else { return lockAll() }
        // Commit an open form only when Done would be enabled; one with errors
        // is discarded rather than saved half-valid.
        if let form = editingEntry {
            if form.canCommit { commit(form) } else { editingEntry = nil }
        }
        if let form = editingGroup {
            if form.canCommit { commitGroup(form) } else { editingGroup = nil }
        }
        pendingGroupDeletion = nil
        guard hasUnsavedChanges, let editor else { return lockAll() }
        Task {
            if await saveChanges(quietly: true) {
                lockAll()
                return
            }
            let message = await writeRecoveryCopy(editor.document)
            lockAll()
            errorMessage = message
        }
    }

    private func writeRecoveryCopy(_ document: KDBX4Document) async -> String {
        guard let key, let databaseURL else { return "Unsaved changes were lost when Latchkee locked." }
        let backupKey = databaseID?.uuidString ?? databaseURL.lastPathComponent
        let persistence = persistence
        do {
            let data = try await KDBX4Writer.serialize(document, key: key)
            let url = try await Task.detached {
                try persistence.saveRecovery(data, named: databaseURL.lastPathComponent, backupKey: backupKey)
            }.value
            return "Latchkee locked while you had changes that couldn't be saved to the database. They were saved to “\(url.lastPathComponent)” in \(url.deletingLastPathComponent().path)."
        } catch {
            log.error("Writing the recovery copy failed: \(String(describing: error), privacy: .public)")
            return "Latchkee locked while you had changes that couldn't be saved, and the recovery copy failed too. The changes were lost."
        }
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
            let data = try await KDBX4Writer.serialize(editor?.document ?? vault.document, key: key)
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

    /// Copy Password (⇧⌘C): concealed, this Mac only, cleared after 15 seconds.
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
        let allowed: Set<UUID>? = if showsBookmarksOnly {
            Set(bookmarkedEntries.keys)
        } else if filtersByGroup {
            selectedGroupID.flatMap { entryIDsByGroup[$0] }
        } else {
            nil
        }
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

/// In-memory session for a registered KeePass database.
///
/// Keeps decrypted vault, key, editor, search index, and selection preserved so
/// users can switch between multiple open databases without entering the master
/// password each time.
final class DatabaseSession {
    let id: UUID
    var databaseID: UUID?
    var databaseURL: URL?
    var state: VaultModel.State
    var scopedDatabase: ScopedDatabaseURL?
    var key: CompositeKey?
    var fingerprint: FileFingerprint?
    var monitor: FileChangeMonitor?
    var hasExternalChange: Bool = false
    var showsConflictSheet: Bool = false
    var hasUnsavedChanges: Bool = false
    var editor: TreeEditor?
    var savedDocument: KDBX4Document?
    var index: SearchIndex?
    var entryIDsByGroup: [UUID: Set<UUID>] = [:]
    var groups: [GroupItem] = []
    var results: [EntryReference] = []
    var selectedGroupID: UUID?
    var showsBookmarksOnly: Bool = false
    var bookmarkedEntries: [UUID: BookmarkColor] = [:]
    var bookmarkedGroups: [UUID: BookmarkColor] = [:]
    var selectedEntryID: UUID?
    var searchText: String = ""
    var searchScope: VaultModel.SearchScope = .allEntries
    var editingEntry: EntryForm?
    var editingGroup: GroupForm?
    var pendingGroupDeletion: GroupDeletion?
    var errorMessage: String?

    init(
        id: UUID,
        databaseID: UUID? = nil,
        databaseURL: URL? = nil,
        state: VaultModel.State = .locked
    ) {
        self.id = id
        self.databaseID = databaseID
        self.databaseURL = databaseURL
        self.state = state
    }

    var isUnlocked: Bool {
        if case .unlocked = state { return true }
        return false
    }

    var vault: Vault? {
        if case .unlocked(let v) = state { return v }
        return nil
    }
}
