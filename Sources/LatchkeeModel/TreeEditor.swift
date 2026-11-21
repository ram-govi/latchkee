import Foundation
import LatchkeeCore

public enum TreeEditError: Error, Equatable, Sendable {
    case entryNotFound(UUID)
    case groupNotFound(UUID)
    /// The document has no `<Root><Group>`.
    case missingRootGroup
    /// A custom field name that Decision 16 refuses: empty, already used in the
    /// entry, or a standard field name; or a rename of a standard field.
    case invalidFieldName(String)
    /// A move Decision 15 refuses: a group into itself or a descendant, the
    /// root group or the recycle bin anywhere, or a new group inside the bin.
    case invalidMove
    /// A delete Decision 15 refuses: the root group, the recycle bin, a group
    /// containing the bin, or emptying a bin that doesn't exist or is off.
    case cannotDelete
    /// An entry already has an attachment with this name.
    case duplicateAttachmentName(String)
}

/// Changes to one entry, applied together by `TreeEditor.updateEntry(_:_:)` so a
/// form save leaves one history version, not one per field.
public struct EntryChanges: Sendable {
    var node: KDBXNode

    /// Sets a string field, adding it if missing. Pass `.protected` for secrets.
    public mutating func setField(_ key: String, to value: FieldValue) {
        let valueNode = KDBXNode.value(value)
        if let i = node.children.firstIndex(where: { $0.name == "String" && $0.child(named: "Key")?.text == key }) {
            node.children[i].setChild(valueNode)
        } else {
            let string = KDBXNode(name: "String", children: [KDBXNode(name: "Key", content: .text(key)), valueNode])
            node.insert(string, after: ["String"], before: ["Binary", "AutoType", "History"])
        }
    }

    /// Removes a custom field. Standard fields (Title, Password, ...) are emptied
    /// instead, because other apps expect them to exist.
    public mutating func removeField(_ key: String) {
        if Entry.standardKeys.contains(key) {
            setField(key, to: .text(""))
        } else {
            node.children.removeAll { $0.name == "String" && $0.child(named: "Key")?.text == key }
        }
    }

    /// Renames a custom field in place, keeping its position and value
    /// (Decision 16). `new` is trimmed of leading and trailing white space;
    /// names compare case-sensitively, as KDBX keys do.
    /// - Throws: `invalidFieldName` when `old` doesn't exist or is a standard
    ///   field, or the new name is empty, standard, or used by another field.
    public mutating func renameField(_ old: String, to new: String) throws(TreeEditError) {
        let name = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !Entry.standardKeys.contains(old) else { throw .invalidFieldName(old) }
        guard !name.isEmpty, !Entry.standardKeys.contains(name) else { throw .invalidFieldName(name) }
        guard let i = stringIndex(old) else { throw .invalidFieldName(old) }
        guard name == old || stringIndex(name) == nil else { throw .invalidFieldName(name) }
        node.children[i].setChild(KDBXNode(name: "Key", content: .text(name)))
    }

    /// Adds `<Binary><Key>name</Key><Value Ref="ref"/></Binary>` after the
    /// entry's existing `<String>` and `<Binary>` elements and before `AutoType`
    /// and `History`. `ref` comes from `TreeEditor.appendProtectedBinary`.
    /// - Throws: `duplicateAttachmentName` when the entry already has one by
    ///   that name (the editor form renames duplicates before this).
    public mutating func addAttachment(name: String, ref: Int) throws(TreeEditError) {
        guard !attachmentNames.contains(name) else { throw .duplicateAttachmentName(name) }
        let binary = KDBXNode(name: "Binary", children: [
            KDBXNode(name: "Key", content: .text(name)),
            KDBXNode(name: "Value", attributes: [.init(name: "Ref", value: String(ref))]),
        ])
        node.insert(binary, after: ["String", "Binary"], before: ["AutoType", "History"])
    }

    /// Removes the entry's attachment with this name. History versions keep
    /// their own references, so the bytes stay until History is trimmed
    /// (CUJ 8, Non-Goal 11).
    public mutating func removeAttachment(_ name: String) {
        node.children.removeAll { $0.name == "Binary" && $0.child(named: "Key")?.text == name }
    }

    public var attachmentNames: [String] {
        node.children(named: "Binary").compactMap { $0.child(named: "Key")?.text }
    }

    private func stringIndex(_ key: String) -> Int? {
        node.children.firstIndex { $0.name == "String" && $0.child(named: "Key")?.text == key }
    }

    public mutating func setTags(_ tags: [String]) {
        let joined = tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ";")
        node.setChild(KDBXNode(name: "Tags", content: joined.isEmpty ? .none : .text(joined)),
                      after: ["UUID", "IconID", "CustomIconUUID", "ForegroundColor", "BackgroundColor",
                              "OverrideURL", "QualityCheck"])
    }

    public mutating func setIconID(_ iconID: Int) {
        node.setChild(KDBXNode(name: "IconID", content: .text(String(iconID))), after: ["UUID"])
    }
}

/// Edits the document tree that saving writes (design item 29, Decision 6).
///
/// Entries and groups are addressed by UUID, because paths shift as nodes move.
/// Every entry edit first copies the entry (without its history) into
/// `<History>`, sets `LastModificationTime`, then trims the history to the
/// database's `HistoryMaxItems` and `HistoryMaxSize`.
///
/// Attachments are added by appending a protected pool item and referencing
/// it; the writer compacts the pool on save (Decision 13).
public struct TreeEditor: Sendable {
    public private(set) var document: KDBX4Document
    private let now: @Sendable () -> Date

    /// KeePass's defaults, used when `<Meta>` doesn't set the limits.
    static let defaultHistoryMaxItems = 10
    static let defaultHistoryMaxSize = 6 * 1024 * 1024

    public init(document: KDBX4Document, now: @escaping @Sendable () -> Date = { Date() }) {
        self.document = document
        self.now = now
    }

    public var vault: Vault { Vault(document: document) }

    // MARK: Entry edits

    /// Applies `changes` to an entry. Nothing is recorded if they leave it unchanged.
    /// If `changes` throws, the entry is left as it was.
    public mutating func updateEntry(_ id: UUID,
                                     _ changes: (inout EntryChanges) throws(TreeEditError) -> Void) throws(TreeEditError) {
        let vault = vault
        guard let entry = vault.entry(id: id) else { throw .entryNotFound(id) }
        var draft = EntryChanges(node: entry.node)
        try changes(&draft)
        guard draft.node != entry.node else { return }

        var updated = draft.node
        let snapshot = entry.node.removingChildren(named: "History")
        let historyIndex = updated.children.firstIndex { $0.name == "History" } ?? {
            updated.children.append(KDBXNode(name: "History"))
            return updated.children.count - 1
        }()
        updated.children[historyIndex].children.append(snapshot)
        updated.setTime("LastModificationTime", now())
        trimHistory(of: &updated.children[historyIndex], vault: vault)

        document.root.modify(at: entry.path) { $0 = updated }
    }

    public mutating func setField(_ key: String, to value: FieldValue, in id: UUID) throws(TreeEditError) {
        try updateEntry(id) { $0.setField(key, to: value) }
    }

    /// Adds a new entry at the end of a group's entries and returns its UUID.
    @discardableResult
    public mutating func addEntry(to groupID: UUID, title: String = "", userName: String = "",
                                  password: SecureBytes? = nil, url: String = "",
                                  notes: String = "", tags: [String] = [],
                                  _ changes: (inout EntryChanges) throws(TreeEditError) -> Void = { _ in }
    ) throws(TreeEditError) -> UUID {
        guard let group = group(id: groupID) else { throw .groupNotFound(groupID) }
        let id = UUID()
        var draft = EntryChanges(node: KDBXNode(name: "Entry", children: [
            KDBXNode(name: "UUID", content: .text(KDBXValues.encode(id))),
            KDBXNode(name: "IconID", content: .text("0")),
            Self.newTimes(now()),
        ]))
        draft.setField("Title", to: .text(title))
        draft.setField("UserName", to: .text(userName))
        draft.setField("Password", to: .protected(password ?? SecureBytes(count: 0)))
        draft.setField("URL", to: .text(url))
        draft.setField("Notes", to: .text(notes))
        if !tags.isEmpty { draft.setTags(tags) }
        // Applied before the entry is inserted, so a new entry has no History.
        try changes(&draft)
        let entry = draft.node
        document.root.modify(at: group.path) { $0.insert(entry, after: ["Entry"], before: ["Group"]) }
        return id
    }

    /// Deletes an entry the way KeePass does: into the recycle bin when it's
    /// enabled (creating the bin if needed), otherwise, or when the entry is
    /// already in the bin, removed with a `<DeletedObject>` record so sync tools
    /// don't bring it back.
    public mutating func deleteEntry(_ id: UUID) throws(TreeEditError) {
        guard let entry = vault.entry(id: id) else { throw .entryNotFound(id) }
        if recycleBinEnabled, !isInRecycleBin(id) {
            let binID = try ensureRecycleBin()
            try moveEntry(id, to: binID)
            return
        }
        document.root.modify(at: entry.path.dropLast()) { $0.children.remove(at: entry.path.last!) }
        recordDeletion(of: id, time: now())
    }

    /// Moves an entry to another group, setting `LocationChanged` and, in KDBX 4.1,
    /// `PreviousParentGroup`. A move is not an edit, so no history is added.
    public mutating func moveEntry(_ id: UUID, to groupID: UUID) throws(TreeEditError) {
        guard let entry = vault.entry(id: id) else { throw .entryNotFound(id) }
        guard group(id: groupID) != nil else { throw .groupNotFound(groupID) }
        let parentPath = Array(entry.path.dropLast())
        let oldParentID = Self.uuid(of: document.root.node(at: parentPath))
        guard oldParentID != groupID else { return }

        var moved = entry.node
        markMoved(&moved, from: oldParentID)
        document.root.modify(at: parentPath) { $0.children.remove(at: entry.path.last!) }
        // Removing the entry can shift the target group's index, so look it up again.
        guard let target = group(id: groupID) else { throw .groupNotFound(groupID) }
        document.root.modify(at: target.path) { $0.insert(moved, after: ["Entry"], before: ["Group"]) }
    }

    // MARK: Attachments (Decisions 13 and 14, Phase 4 step 4)

    /// Appends a file's bytes to the pool as a new protected item and returns
    /// its index. It does not touch any entry: pass the index to
    /// `EntryChanges.addAttachment` in the same commit.
    public mutating func appendProtectedBinary(_ bytes: SecureBytes) -> Int {
        document.innerHeader.addProtectedBinary(bytes)
    }

    // MARK: Group edits (Decision 15, Phase 4 step 3)

    /// Adds a group as the last child of `parent` and returns its UUID.
    /// - Throws: `invalidMove` when `parent` is the recycle bin or inside it.
    @discardableResult
    public mutating func addGroup(to parent: UUID, name: String) throws(TreeEditError) -> UUID {
        guard let parentGroup = group(id: parent) else { throw .groupNotFound(parent) }
        if isInRecycleBin(parent) { throw .invalidMove }
        let id = UUID()
        let node = KDBXNode(name: "Group", children: [
            KDBXNode(name: "UUID", content: .text(KDBXValues.encode(id))),
            KDBXNode(name: "Name", content: .text(name)),
            KDBXNode(name: "IconID", content: .text("48")),
            Self.newTimes(now()),
            KDBXNode(name: "IsExpanded", content: .text("True")),
        ])
        document.root.modify(at: parentGroup.path) { $0.children.append(node) }
        return id
    }

    /// Changes a group's name, notes, and icon. Empty notes remove `<Notes>`;
    /// choosing a different standard icon removes `CustomIconUUID`. Groups have
    /// no History in KDBX, so only `LastModificationTime` records the edit.
    public mutating func updateGroup(_ id: UUID, name: String, notes: String, iconID: Int) throws(TreeEditError) {
        guard let current = group(id: id) else { throw .groupNotFound(id) }
        var node = current.node
        node.setChild(KDBXNode(name: "Name", content: .text(name)), after: ["UUID"])
        if notes.isEmpty {
            node.children.removeAll { $0.name == "Notes" }
        } else {
            node.setChild(KDBXNode(name: "Notes", content: .text(notes)), after: ["Name"])
        }
        if current.iconID != iconID {
            node.setChild(KDBXNode(name: "IconID", content: .text(String(iconID))), after: ["Notes", "Name"])
            node.children.removeAll { $0.name == "CustomIconUUID" }
        }
        guard node != current.node else { return }
        node.setTime("LastModificationTime", now())
        document.root.modify(at: current.path) { $0 = node }
    }

    /// Moves a group (with everything in it) to the end of another group,
    /// setting `LocationChanged` and, in KDBX 4.1, `PreviousParentGroup`.
    /// Moving to the current parent changes nothing.
    /// - Throws: `invalidMove` for the root group, the recycle bin, or a move
    ///   into the group itself or one of its descendants.
    public mutating func moveGroup(_ id: UUID, to parent: UUID) throws(TreeEditError) {
        guard let moving = group(id: id) else { throw .groupNotFound(id) }
        guard group(id: parent) != nil else { throw .groupNotFound(parent) }
        guard id != vault.rootGroup?.id, id != vault.recycleBinID, !isInside(parent, group: id) else {
            throw .invalidMove
        }
        let parentPath = Array(moving.path.dropLast())
        let oldParentID = Self.uuid(of: document.root.node(at: parentPath))
        guard oldParentID != parent else { return }

        var moved = moving.node
        markMoved(&moved, from: oldParentID)
        document.root.modify(at: parentPath) { $0.children.remove(at: moving.path.last!) }
        // Removing the group can shift the target's index, so look it up again.
        guard let target = group(id: parent) else { throw .groupNotFound(parent) }
        document.root.modify(at: target.path) { $0.children.append(moved) }
    }

    /// Deletes a group the way KeePass does: into the recycle bin when it's on
    /// (creating the bin if needed); permanently when the bin is off or the
    /// group is already inside it, recording every group and entry removed.
    /// - Throws: `cannotDelete` for the root group, the bin, or a group that
    ///   contains the bin.
    public mutating func deleteGroup(_ id: UUID) throws(TreeEditError) {
        guard group(id: id) != nil else { throw .groupNotFound(id) }
        let binID = vault.recycleBinID
        guard id != vault.rootGroup?.id, id != binID, !(binID.map { isInside($0, group: id) } ?? false) else {
            throw .cannotDelete
        }
        if recycleBinEnabled, !isInRecycleBin(id) {
            let bin = try ensureRecycleBin()
            try moveGroup(id, to: bin)
            return
        }
        removePermanently(id, time: now())
    }

    /// Deletes everything in the recycle bin permanently, with one deletion
    /// time for every record.
    /// - Throws: `cannotDelete` when there is no bin or it is turned off.
    public mutating func emptyRecycleBin() throws(TreeEditError) {
        guard recycleBinEnabled, let binID = vault.recycleBinID, let bin = group(id: binID) else {
            throw .cannotDelete
        }
        let time = now()
        for entryID in bin.entries.compactMap(\.id) {
            guard let entry = vault.entry(id: entryID) else { continue }
            document.root.modify(at: entry.path.dropLast()) { $0.children.remove(at: entry.path.last!) }
            recordDeletion(of: entryID, time: time)
        }
        for groupID in bin.groups.compactMap(\.id) { removePermanently(groupID, time: time) }
    }

    /// Counts what an Empty Recycle Bin or a permanent delete of `id` removes:
    /// the groups and entries at and below it (the bin itself is not counted).
    public func deletionCounts(of id: UUID) -> (groups: Int, entries: Int) {
        guard let start = group(id: id) else { return (0, 0) }
        var groups = id == vault.recycleBinID ? 0 : 1
        var entries = start.entries.count
        func walk(_ group: Group) {
            for child in group.groups {
                groups += 1
                entries += child.entries.count
                walk(child)
            }
        }
        walk(start)
        return (groups, entries)
    }

    /// True when the group or entry `id` is the group `groupID` or anywhere
    /// below it.
    public func isInside(_ id: UUID, group groupID: UUID) -> Bool {
        guard let container = group(id: groupID) else { return false }
        func contains(_ group: Group) -> Bool {
            group.id == id || group.entries.contains { $0.id == id } || group.groups.contains(where: contains)
        }
        return contains(container)
    }

    /// Removes a group and records a `DeletedObject` for it and for every group
    /// and entry under it, all with `time`, as KeePassXC does; KeePassXC's merge
    /// would bring back anything left unrecorded. Meta fields that point at a
    /// removed group are reset to the all-zero UUID.
    private mutating func removePermanently(_ id: UUID, time: Date) {
        guard let removed = group(id: id) else { return }
        var groupIDs: [UUID] = []
        var entryIDs: [UUID] = []
        func collect(_ group: Group) {
            if let id = group.id { groupIDs.append(id) }
            entryIDs += group.entries.compactMap(\.id)
            for child in group.groups { collect(child) }
        }
        collect(removed)
        document.root.modify(at: removed.path.dropLast()) { $0.children.remove(at: removed.path.last!) }
        for entryID in entryIDs { recordDeletion(of: entryID, time: time) }
        for groupID in groupIDs { recordDeletion(of: groupID, time: time) }

        let removedSet = Set(groupIDs)
        let zero = KDBXValues.encode(KDBXValues.zeroUUID)
        modifyMeta { meta in
            for field in ["LastSelectedGroup", "LastTopVisibleGroup", "EntryTemplatesGroup"] {
                guard let i = meta.children.firstIndex(where: { $0.name == field }),
                      let pointed = KDBXValues.uuid(meta.children[i].text), removedSet.contains(pointed) else { continue }
                meta.children[i] = KDBXNode(name: field, content: .text(zero))
                if field == "EntryTemplatesGroup" {
                    meta.setChild(KDBXNode(name: "EntryTemplatesGroupChanged", content: .text(KDBXValues.encode(time))),
                                  after: ["EntryTemplatesGroup"])
                }
            }
        }
    }

    /// Sets `LocationChanged` and, in KDBX 4.1, `PreviousParentGroup` (before
    /// `Times`, as KeePassXC writes it).
    private func markMoved(_ node: inout KDBXNode, from oldParentID: UUID?) {
        node.setTime("LocationChanged", now())
        if document.header.versionMinor >= 1, let oldParentID {
            node.setChild(KDBXNode(name: "PreviousParentGroup", content: .text(KDBXValues.encode(oldParentID))),
                          before: ["Times", "String", "Binary", "AutoType", "History", "IsExpanded", "Entry", "Group"])
        }
    }

    // MARK: History

    private func trimHistory(of history: inout KDBXNode, vault: Vault) {
        let maxItems = vault.historyMaxItems ?? Self.defaultHistoryMaxItems
        let maxSize = vault.historyMaxSize ?? Self.defaultHistoryMaxSize
        let binaries = vault.binaries
        func entryCount() -> Int { history.children.count(where: { $0.name == "Entry" }) }
        func dropOldest() {
            if let i = history.children.firstIndex(where: { $0.name == "Entry" }) { history.children.remove(at: i) }
        }
        // Negative limits mean unlimited (KeePass writes -1).
        if maxItems >= 0 {
            while entryCount() > maxItems { dropOldest() }
        }
        if maxSize >= 0 {
            func totalSize() -> Int {
                history.children.reduce(0) { $0 + ($1.name == "Entry" ? Self.estimatedSize($1, binaries) : 0) }
            }
            while entryCount() > 0, totalSize() > maxSize { dropOldest() }
        }
    }

    /// Approximate stored size of a history entry: its text and secret bytes plus
    /// referenced attachments, close to how KeePass and KeePassXC count it.
    static func estimatedSize(_ node: KDBXNode, _ binaries: [InnerHeader.Binary]) -> Int {
        var size: Int
        switch node.content {
        case .none: size = 0
        case .text(let text): size = text.utf8.count
        case .protected(let secret): size = secret.count
        }
        if node.name == "Value", let ref = node.attribute("Ref").flatMap(Int.init), binaries.indices.contains(ref) {
            size += binaries[ref].size
        }
        return node.children.reduce(size) { $0 + estimatedSize($1, binaries) }
    }

    // MARK: Recycle bin and deletions

    private var meta: KDBXNode? { document.root.child(named: "Meta") }

    public var recycleBinEnabled: Bool {
        KDBXValues.bool(meta?.child(named: "RecycleBinEnabled")?.text) ?? false
    }

    /// True when `id` (a group or entry) is inside the recycle bin at any
    /// depth, or is the bin itself.
    public func isInRecycleBin(_ id: UUID) -> Bool {
        guard let binID = vault.recycleBinID else { return false }
        return isInside(id, group: binID)
    }

    /// The recycle bin's UUID, creating the group under the root group (as KeePass
    /// does) when Meta names none or the named group is gone.
    private mutating func ensureRecycleBin() throws(TreeEditError) -> UUID {
        guard let root = vault.rootGroup else { throw .missingRootGroup }
        if let binID = vault.recycleBinID, binID != root.id, group(id: binID) != nil { return binID }
        let id = UUID()
        let bin = KDBXNode(name: "Group", children: [
            KDBXNode(name: "UUID", content: .text(KDBXValues.encode(id))),
            KDBXNode(name: "Name", content: .text("Recycle Bin")),
            KDBXNode(name: "IconID", content: .text("43")),
            Self.newTimes(now()),
            KDBXNode(name: "IsExpanded", content: .text("False")),
            KDBXNode(name: "EnableAutoType", content: .text("False")),
            KDBXNode(name: "EnableSearching", content: .text("False")),
        ])
        document.root.modify(at: root.path) { $0.children.append(bin) }
        let time = KDBXValues.encode(now())
        modifyMeta {
            $0.setChild(KDBXNode(name: "RecycleBinUUID", content: .text(KDBXValues.encode(id))),
                        after: ["RecycleBinEnabled"])
            $0.setChild(KDBXNode(name: "RecycleBinChanged", content: .text(time)), after: ["RecycleBinUUID"])
        }
        return id
    }

    private mutating func modifyMeta(_ body: (inout KDBXNode) -> Void) {
        guard let i = document.root.children.firstIndex(where: { $0.name == "Meta" }) else { return }
        body(&document.root.children[i])
    }

    private mutating func recordDeletion(of id: UUID, time: Date) {
        guard let rootIndex = document.root.children.firstIndex(where: { $0.name == "Root" }) else { return }
        let record = KDBXNode(name: "DeletedObject", children: [
            KDBXNode(name: "UUID", content: .text(KDBXValues.encode(id))),
            KDBXNode(name: "DeletionTime", content: .text(KDBXValues.encode(time))),
        ])
        var root = document.root.children[rootIndex]
        if let i = root.children.firstIndex(where: { $0.name == "DeletedObjects" }) {
            root.children[i].children.append(record)
        } else {
            root.children.append(KDBXNode(name: "DeletedObjects", children: [record]))
        }
        document.root.children[rootIndex] = root
    }

    // MARK: Lookup

    func group(id: UUID) -> Group? {
        vault.group(id: id)
    }

    private static func uuid(of node: KDBXNode?) -> UUID? {
        KDBXValues.uuid(node?.child(named: "UUID")?.text)
    }

    static func newTimes(_ date: Date) -> KDBXNode {
        let time = KDBXValues.encode(date)
        return KDBXNode(name: "Times", children: [
            KDBXNode(name: "CreationTime", content: .text(time)),
            KDBXNode(name: "LastModificationTime", content: .text(time)),
            KDBXNode(name: "LastAccessTime", content: .text(time)),
            KDBXNode(name: "ExpiryTime", content: .text(time)),
            KDBXNode(name: "Expires", content: .text("False")),
            KDBXNode(name: "UsageCount", content: .text("0")),
            KDBXNode(name: "LocationChanged", content: .text(time)),
        ])
    }
}

// MARK: - Node helpers

extension KDBXNode {
    static func value(_ value: FieldValue) -> KDBXNode {
        switch value {
        case .text(let text):
            KDBXNode(name: "Value", content: text.isEmpty ? .none : .text(text))
        case .protected(let secret):
            KDBXNode(name: "Value", attributes: [.init(name: "Protected", value: "True")], content: .protected(secret))
        }
    }

    /// Follows child indices from this node.
    func node(at path: [Int]) -> KDBXNode? {
        var node = self
        for index in path {
            guard node.children.indices.contains(index) else { return nil }
            node = node.children[index]
        }
        return node
    }

    /// Runs `body` on the node at `path` (child indices from this node).
    mutating func modify(at path: some Collection<Int>, _ body: (inout KDBXNode) -> Void) {
        guard let first = path.first else { return body(&self) }
        children[first].modify(at: path.dropFirst(), body)
    }

    func removingChildren(named name: String) -> KDBXNode {
        var copy = self
        copy.children.removeAll { $0.name == name }
        return copy
    }

    /// Inserts after the last child named in `after`; failing that, before the
    /// first child named in `before`; failing that, at the end. Keeps the element
    /// order KeePass writes.
    mutating func insert(_ child: KDBXNode, after: Set<String> = [], before: Set<String> = []) {
        if let i = children.lastIndex(where: { after.contains($0.name) }) {
            children.insert(child, at: i + 1)
        } else if let i = children.firstIndex(where: { before.contains($0.name) }) {
            children.insert(child, at: i)
        } else {
            children.append(child)
        }
    }

    /// Replaces the first child with the same name, or inserts it.
    mutating func setChild(_ child: KDBXNode, after: Set<String> = [], before: Set<String> = []) {
        if let i = children.firstIndex(where: { $0.name == child.name }) {
            children[i] = child
        } else {
            insert(child, after: after, before: before)
        }
    }

    /// Sets a time inside `<Times>`, creating either if missing.
    mutating func setTime(_ name: String, _ date: Date) {
        let time = KDBXNode(name: name, content: .text(KDBXValues.encode(date)))
        if let i = children.firstIndex(where: { $0.name == "Times" }) {
            children[i].setChild(time)
        } else {
            insert(KDBXNode(name: "Times", children: [time]), before: ["String", "Binary", "AutoType", "History"])
        }
    }
}
