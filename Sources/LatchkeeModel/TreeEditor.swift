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
/// Attachments are not added, removed, or replaced: `<Binary>` references index
/// into the inner-header pool, which the writer emits unchanged.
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
        if recycleBinEnabled, !isInRecycleBin(entry) {
            let binID = try ensureRecycleBin()
            try moveEntry(id, to: binID)
            return
        }
        document.root.modify(at: entry.path.dropLast()) { $0.children.remove(at: entry.path.last!) }
        recordDeletion(of: id)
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
        moved.setTime("LocationChanged", now())
        if document.header.versionMinor >= 1, let oldParentID {
            moved.setChild(KDBXNode(name: "PreviousParentGroup", content: .text(KDBXValues.encode(oldParentID))),
                           before: ["Times", "String", "Binary", "AutoType", "History"])
        }
        document.root.modify(at: parentPath) { $0.children.remove(at: entry.path.last!) }
        // Removing the entry can shift the target group's index, so look it up again.
        guard let target = group(id: groupID) else { throw .groupNotFound(groupID) }
        document.root.modify(at: target.path) { $0.insert(moved, after: ["Entry"], before: ["Group"]) }
    }

    // MARK: History

    private func trimHistory(of history: inout KDBXNode, vault: Vault) {
        let maxItems = vault.historyMaxItems ?? Self.defaultHistoryMaxItems
        let maxSize = vault.historyMaxSize ?? Self.defaultHistoryMaxSize
        let binarySizes = vault.binarySizes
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
                history.children.reduce(0) { $0 + ($1.name == "Entry" ? Self.estimatedSize($1, binarySizes) : 0) }
            }
            while entryCount() > 0, totalSize() > maxSize { dropOldest() }
        }
    }

    /// Approximate stored size of a history entry: its text and secret bytes plus
    /// referenced attachments, close to how KeePass and KeePassXC count it.
    static func estimatedSize(_ node: KDBXNode, _ binarySizes: [Int]) -> Int {
        var size: Int
        switch node.content {
        case .none: size = 0
        case .text(let text): size = text.utf8.count
        case .protected(let secret): size = secret.count
        }
        if node.name == "Value", let ref = node.attribute("Ref").flatMap(Int.init), binarySizes.indices.contains(ref) {
            size += binarySizes[ref]
        }
        return node.children.reduce(size) { $0 + estimatedSize($1, binarySizes) }
    }

    // MARK: Recycle bin and deletions

    private var meta: KDBXNode? { document.root.child(named: "Meta") }

    private var recycleBinEnabled: Bool {
        KDBXValues.bool(meta?.child(named: "RecycleBinEnabled")?.text) ?? false
    }

    private func isInRecycleBin(_ entry: Entry) -> Bool {
        guard let binID = vault.recycleBinID else { return false }
        return Self.uuid(of: document.root.node(at: Array(entry.path.dropLast()))) == binID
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

    private mutating func recordDeletion(of id: UUID) {
        guard let rootIndex = document.root.children.firstIndex(where: { $0.name == "Root" }) else { return }
        let record = KDBXNode(name: "DeletedObject", children: [
            KDBXNode(name: "UUID", content: .text(KDBXValues.encode(id))),
            KDBXNode(name: "DeletionTime", content: .text(KDBXValues.encode(now()))),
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
        guard let root = vault.rootGroup else { return nil }
        func find(_ group: Group) -> Group? {
            if group.id == id { return group }
            for child in group.groups { if let found = find(child) { return found } }
            return nil
        }
        return find(root)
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
