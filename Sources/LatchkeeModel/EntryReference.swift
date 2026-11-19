import Foundation

/// Non-secret projection of an entry for lists and search (design item 30).
///
/// Holds no password or protected field. Built after unlock and dropped on lock.
public struct EntryReference: Sendable, Identifiable, Hashable {
    public let id: UUID
    public let title: String
    public let userName: String
    public let url: String
    public let tags: [String]
    /// Group names from the top-level group down to the entry's group.
    public let groupPath: [String]
    /// KeePass standard icon number, if set.
    public var iconID: Int? = nil
}

extension Vault {
    /// References for every current entry outside the recycle bin. Entries without
    /// a valid UUID are skipped (they cannot be addressed later).
    public func entryReferences() -> [EntryReference] {
        allEntries().compactMap { entry, groupPath in
            guard let id = entry.id else { return nil }
            return EntryReference(id: id, title: entry.title, userName: entry.userName,
                                  url: entry.url, tags: entry.tags, groupPath: groupPath,
                                  iconID: entry.iconID)
        }
    }
}
