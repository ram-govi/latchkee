/// The Decision 16 rules for the names in an entry form's Fields section,
/// checked as the user types. `EntryChanges.renameField` enforces the same
/// rules on commit.
public enum CustomFieldNames {
    public enum Problem: Equatable, Sendable {
        case empty
        case standard(String)
        case duplicate(String)
        /// A rename onto a name another row is renaming away from.
        case swap
    }

    /// One row of the form: the name it had when the form opened (nil for a
    /// new row) and the name typed now.
    public struct Row: Equatable, Sendable {
        public var originalName: String?
        public var name: String

        public init(originalName: String?, name: String) {
            self.originalName = originalName
            self.name = name
        }

        public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
        public var isRenamed: Bool { originalName.map { $0 != trimmedName } ?? false }
    }

    /// The problem with each row's name, in row order (nil when it's fine).
    /// Names are trimmed and compared case-sensitively, as KDBX keys are.
    public static func problems(_ rows: [Row]) -> [Problem?] {
        rows.indices.map { i in problem(at: i, in: rows) }
    }

    public static func problem(at index: Int, in rows: [Row]) -> Problem? {
        let row = rows[index]
        let name = row.trimmedName
        if name.isEmpty { return .empty }
        if Entry.standardKeys.contains(name) { return .standard(name) }
        let others = rows.indices.filter { $0 != index }.map { rows[$0] }
        if others.contains(where: { $0.trimmedName == name }) { return .duplicate(name) }
        // Renames would have to run in a particular order; refuse instead. A new
        // row may take the name, because renames are applied before new fields.
        if row.isRenamed, others.contains(where: { $0.originalName == name && $0.isRenamed }) {
            return .swap
        }
        return nil
    }
}
