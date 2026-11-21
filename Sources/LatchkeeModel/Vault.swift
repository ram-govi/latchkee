import Foundation
import LatchkeeCore

/// Read-only view of an opened database (design item 28).
public struct Vault: Sendable {
    public let document: KDBX4Document
    /// The attachment pool, passed to every `Group` and `Entry` view.
    public let binaries: [InnerHeader.Binary]

    public init(document: KDBX4Document) {
        self.document = document
        binaries = document.innerHeader.binaries
    }

    private var meta: KDBXNode? { document.root.child(named: "Meta") }

    public var name: String { meta?.child(named: "DatabaseName")?.text ?? "" }
    public var generator: String { meta?.child(named: "Generator")?.text ?? "" }
    public var historyMaxItems: Int? { KDBXValues.int(meta?.child(named: "HistoryMaxItems")?.text) }
    public var historyMaxSize: Int? { KDBXValues.int(meta?.child(named: "HistoryMaxSize")?.text) }

    /// The recycle bin group's UUID, if the recycle bin is enabled and named.
    /// KeePass writes the all-zero UUID when no bin exists yet.
    public var recycleBinID: UUID? {
        guard KDBXValues.bool(meta?.child(named: "RecycleBinEnabled")?.text) ?? false,
              let id = KDBXValues.uuid(meta?.child(named: "RecycleBinUUID")?.text),
              id != KDBXValues.zeroUUID else { return nil }
        return id
    }

    /// The single top-level group under `<Root>`.
    public var rootGroup: Group? {
        guard let rootIndex = document.root.children.firstIndex(where: { $0.name == "Root" }) else { return nil }
        let root = document.root.children[rootIndex]
        guard let groupIndex = root.children.firstIndex(where: { $0.name == "Group" }) else { return nil }
        return Group(node: root.children[groupIndex], path: [rootIndex, groupIndex], binaries: binaries)
    }

    /// Every current entry (not history), depth first, with its group names.
    /// Entries in the recycle bin are skipped unless `includeRecycleBin` is true.
    public func allEntries(includeRecycleBin: Bool = false) -> [(entry: Entry, groupPath: [String])] {
        guard let rootGroup else { return [] }
        let binID = includeRecycleBin ? nil : recycleBinID
        var result: [(entry: Entry, groupPath: [String])] = []
        func walk(_ group: Group, _ names: [String]) {
            if let binID, group.id == binID { return }
            let names = names + [group.name]
            for entry in group.entries { result.append((entry, names)) }
            for child in group.groups { walk(child, names) }
        }
        walk(rootGroup, [])
        return result
    }

    public func entry(id: UUID) -> Entry? {
        allEntries(includeRecycleBin: true).first { $0.entry.id == id }?.entry
    }

    /// The group with this UUID, at any depth (the root and the bin included).
    public func group(id: UUID) -> Group? {
        guard let rootGroup else { return nil }
        func find(_ group: Group) -> Group? {
            if group.id == id { return group }
            return group.groups.lazy.compactMap(find).first
        }
        return find(rootGroup)
    }

    /// The UUID of the group directly holding the group or entry `id`.
    public func parentGroupID(of id: UUID) -> UUID? {
        guard let rootGroup else { return nil }
        func find(_ group: Group) -> UUID? {
            if group.entries.contains(where: { $0.id == id }) || group.groups.contains(where: { $0.id == id }) {
                return group.id
            }
            return group.groups.lazy.compactMap(find).first
        }
        return find(rootGroup)
    }
}
