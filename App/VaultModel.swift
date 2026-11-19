import AppKit
import Foundation
import LatchkeeCore
import LatchkeeModel
import LatchkeeSearch
import LatchkeeSecurity
import Observation
import UniformTypeIdentifiers

/// App state for Phase 1 (design item 39): choose a database, unlock it, browse
/// and search it read-only, and lock it again.
@MainActor
@Observable
final class VaultModel {
    enum State {
        case noDatabase
        case locked
        case unlocking
        case unlocked(Vault)
    }

    private(set) var state: State = .noDatabase
    private(set) var databaseURL: URL?
    private(set) var errorMessage: String?

    // Browsing state (only meaningful while unlocked).
    private(set) var groups: [GroupItem] = []
    private(set) var results: [EntryReference] = []
    var selectedGroupID: UUID? { didSet { refreshResults() } }
    var selectedEntryID: UUID?
    var searchText = "" { didSet { refreshResults() } }

    let pasteboard = PasteboardService()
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

    // MARK: Choosing and unlocking

    func chooseDatabase() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "kdbx") ?? .data]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a KeePass database"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        lock()
        databaseURL = url
        errorMessage = nil
        state = .locked
    }

    func chooseKeyFile() -> URL? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.message = "Choose the key file for this database"
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// - Parameter password: nil means "no password" (keyfile-only database).
    func unlock(password: String?, keyFileURL: URL?) {
        guard case .locked = state, let databaseURL else { return }
        errorMessage = nil
        state = .unlocking
        unlockTask = Task {
            do {
                let data = try Self.read(databaseURL)
                let keyFile = try keyFileURL.map(Self.read)
                let key = try CompositeKey(password: password, keyFile: keyFile)
                let document = try await KDBX4Reader.open(data: data, key: key)
                try Task.checkCancellation()
                let vault = Vault(document: document)
                await install(vault)
            } catch let error as KDBXError where error == .cancelled {
                state = .locked
            } catch is CancellationError {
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

    func cancelUnlock() {
        unlockTask?.cancel()
    }

    private func install(_ vault: Vault) async {
        let index = SearchIndex(vault: vault)
        self.index = index
        groups = GroupItem.tree(from: vault)
        entryIDsByGroup = GroupItem.entryIDsByGroup(vault)
        selectedGroupID = nil
        selectedEntryID = nil
        searchText = ""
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
        groups = []
        results = []
        entryIDsByGroup = [:]
        selectedEntryID = nil
        selectedGroupID = nil
        searchText = ""
        if databaseURL != nil { state = .locked }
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

    // MARK: Searching

    private func refreshResults() {
        guard let index else { return }
        let query = searchText
        let allowed = selectedGroupID.flatMap { entryIDsByGroup[$0] }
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
