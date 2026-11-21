import Foundation
import LatchkeeCore

/// Value of an entry string field.
public enum FieldValue: Equatable, Sendable {
    case text(String)
    case protected(SecureBytes)

    public var isProtected: Bool {
        if case .protected = self { true } else { false }
    }
}

/// A custom (non-standard) string field of an entry.
public struct CustomField: Equatable, Sendable {
    public let key: String
    public let value: FieldValue
}

/// An attachment reference; the bytes live in the inner header's binary pool.
public struct AttachmentMetadata: Equatable, Sendable {
    public let name: String
    /// Index into the inner header binary pool (`<Value Ref="n"/>`).
    public let poolIndex: Int
    /// Size in bytes, or nil if the reference points outside the pool.
    public let size: Int?
}

/// Read-only view of an `<Entry>` node (design item 28).
///
/// Holds the node and its path from the document root (child indices), so Phase 3
/// edits can address the same node. Field values are read from the node on access.
public struct Entry: Sendable {
    public let node: KDBXNode
    public let path: [Int]
    let binaries: [InnerHeader.Binary]

    /// The five standard string fields every KeePass entry has.
    public static let standardKeys: Set<String> = ["Title", "UserName", "Password", "URL", "Notes"]

    init(node: KDBXNode, path: [Int], binaries: [InnerHeader.Binary]) {
        self.node = node
        self.path = path
        self.binaries = binaries
    }

    public var id: UUID? { KDBXValues.uuid(node.child(named: "UUID")?.text) }
    public var iconID: Int? { KDBXValues.int(node.child(named: "IconID")?.text) }
    public var times: ItemTimes { ItemTimes(node.child(named: "Times")) }

    /// Raw value of the string field `key`, protected or not.
    public func field(_ key: String) -> FieldValue? {
        guard let value = node.children(named: "String").first(where: { $0.child(named: "Key")?.text == key })?
            .child(named: "Value") else { return nil }
        switch value.content {
        case .none: return .text("")
        case .text(let text): return .text(text)
        case .protected(let secret): return .protected(secret)
        }
    }

    /// Plain text of a field; protected fields return "" (use `field(_:)`).
    func text(_ key: String) -> String {
        if case .text(let value)? = field(key) { value } else { "" }
    }

    public var title: String { text("Title") }
    public var userName: String { text("UserName") }
    public var url: String { text("URL") }
    public var notes: String { text("Notes") }

    /// The password as secret bytes. Some writers store it unprotected; it is then
    /// copied into `SecureBytes` so callers handle one type.
    public var password: SecureBytes? {
        switch field("Password") {
        case .protected(let secret)?: secret
        case .text(let text)?: text.isEmpty ? nil : SecureBytes(copying: Array(text.utf8))
        case nil: nil
        }
    }

    /// Tags, split on ";" and "," (KeePassXC and KeePass use different separators).
    public var tags: [String] {
        (node.child(named: "Tags")?.text ?? "")
            .split(whereSeparator: { $0 == ";" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public var customFields: [CustomField] {
        node.children(named: "String").compactMap { string in
            guard let key = string.child(named: "Key")?.text, !Self.standardKeys.contains(key),
                  let value = field(key) else { return nil }
            return CustomField(key: key, value: value)
        }
    }

    public var attachments: [AttachmentMetadata] {
        node.children(named: "Binary").compactMap { binary in
            guard let name = binary.child(named: "Key")?.text,
                  let ref = binary.child(named: "Value")?.attribute("Ref").flatMap({ Int($0) }) else { return nil }
            let size = binaries.indices.contains(ref) ? binaries[ref].size : nil
            return AttachmentMetadata(name: name, poolIndex: ref, size: size)
        }
    }

    /// The bytes of the attachment with this name, for the inspector's text
    /// view and Export; nil when there is none or its reference is broken.
    public func attachmentContent(named name: String) -> InnerHeader.Binary.Content? {
        guard let ref = attachments.first(where: { $0.name == name })?.poolIndex,
              binaries.indices.contains(ref) else { return nil }
        return binaries[ref].content
    }

    /// Earlier versions of this entry, as stored (oldest first).
    public var history: [Entry] {
        guard let historyIndex = node.children.firstIndex(where: { $0.name == "History" }) else { return [] }
        return node.children[historyIndex].children.enumerated().compactMap { index, child in
            child.name == "Entry"
                ? Entry(node: child, path: path + [historyIndex, index], binaries: binaries)
                : nil
        }
    }
}
