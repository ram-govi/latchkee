/// One element of the KDBX XML document (Decision 6, design item 22; named
/// `KDBXNode` because Foundation already defines `XMLNode` on macOS).
///
/// The node tree is the copy written back on save; model types are read-only
/// views over it. Protected values are held as `SecureBytes`, never as text.
public struct KDBXNode: Equatable, Sendable {
    public struct Attribute: Equatable, Sendable {
        public var name: String
        public var value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public enum Content: Equatable, Sendable {
        case none
        case text(String)
        /// Decrypted value of an element with `Protected="True"`.
        case protected(SecureBytes)
    }

    /// Child nodes, either as a tree or packed into one buffer (`PackedNodes`).
    enum ChildStorage: Sendable {
        case nodes([KDBXNode])
        case packed(PackedNodes)
    }

    public var name: String
    /// Sorted by name: `XMLParser` reports attributes without their source order.
    public var attributes: [Attribute]
    private(set) var childStorage: ChildStorage
    public var content: Content

    public init(name: String, attributes: [Attribute] = [], children: [KDBXNode] = [], content: Content = .none) {
        self.name = name
        self.attributes = attributes
        childStorage = .nodes(children)
        self.content = content
    }

    init(name: String, attributes: [Attribute], packedChildren: PackedNodes, content: Content) {
        self.name = name
        self.attributes = attributes
        childStorage = .packed(packedChildren)
        self.content = content
    }

    /// The child nodes. Packed children are unpacked on every read; a change
    /// stores them as a tree again.
    public var children: [KDBXNode] {
        get {
            switch childStorage {
            case .nodes(let nodes): nodes
            case .packed(let packed): packed.unpack()
            }
        }
        set {
            childStorage = .nodes(newValue)
        }
        _modify {
            var nodes: [KDBXNode]
            switch childStorage {
            case .nodes(let current): nodes = current
            case .packed(let packed): nodes = packed.unpack()
            }
            // Drop the stored reference so the array is unique while it is changed.
            childStorage = .nodes([])
            defer { childStorage = .nodes(nodes) }
            yield &nodes
        }
    }

    /// True when the children are packed (for tests and measurements).
    public var hasPackedChildren: Bool {
        if case .packed = childStorage { true } else { false }
    }

    /// Equal names, attributes, content, and children; packed children compare
    /// by their bytes without unpacking when both sides are packed.
    public static func == (lhs: KDBXNode, rhs: KDBXNode) -> Bool {
        guard lhs.name == rhs.name, lhs.attributes == rhs.attributes, lhs.content == rhs.content else {
            return false
        }
        switch (lhs.childStorage, rhs.childStorage) {
        case let (.nodes(a), .nodes(b)): return a == b
        // The encoding is deterministic, so equal trees give equal bytes.
        case let (.packed(a), .packed(b)): return a == b
        default: return lhs.children == rhs.children
        }
    }

    public func attribute(_ name: String) -> String? {
        attributes.first { $0.name == name }?.value
    }

    public func children(named name: String) -> [KDBXNode] {
        children.filter { $0.name == name }
    }

    public func child(named name: String) -> KDBXNode? {
        children.first { $0.name == name }
    }

    /// Follows the first child with each name, e.g. `["Meta", "Generator"]`.
    public func node(at path: [String]) -> KDBXNode? {
        path.reduce(self as KDBXNode?) { $0?.child(named: $1) }
    }

    /// Element whose children `compacted()` packs: an entry's earlier versions.
    static let packedElement = "History"

    /// A deep copy with exact-size arrays and freshly allocated strings
    /// (protected values are shared, not copied), with every `History`
    /// element's children packed (`PackedNodes`). Parsing interleaves the
    /// tree's allocations with short-lived ones, which leaves the tree spread
    /// over pages that cannot be returned; copying it once afterwards packs it
    /// onto new pages and lets the old ones go (design item 57).
    public func compacted() -> KDBXNode {
        var names: [String: String] = [:]
        return compacted(sharingNames: &names)
    }

    /// Element and attribute names repeat on every entry; long ones share one copy.
    private func compacted(sharingNames names: inout [String: String]) -> KDBXNode {
        func shared(_ name: String) -> String {
            if name.utf8.count <= 15 { return name }
            if let known = names[name] { return known }
            let copy = Self.fresh(name)
            names[copy] = copy
            return copy
        }
        var packed: PackedNodes?
        var children: [KDBXNode] = []
        switch childStorage {
        case .packed(let existing):
            packed = existing
        case .nodes(let nodes) where name == Self.packedElement && !nodes.isEmpty:
            packed = PackedNodes(nodes)
        case .nodes(let nodes):
            if !nodes.isEmpty {
                children.reserveCapacity(nodes.count)
                for child in nodes { children.append(child.compacted(sharingNames: &names)) }
            }
        }
        var attributes: [Attribute] = []
        if !self.attributes.isEmpty {
            attributes.reserveCapacity(self.attributes.count)
            for attribute in self.attributes {
                attributes.append(Attribute(name: shared(attribute.name), value: Self.fresh(attribute.value)))
            }
        }
        let content: Content
        switch self.content {
        case .text(let text): content = .text(Self.fresh(text))
        case .none, .protected: content = self.content
        }
        if let packed {
            return KDBXNode(name: shared(name), attributes: attributes, packedChildren: packed, content: content)
        }
        return KDBXNode(name: shared(name), attributes: attributes, children: children, content: content)
    }

    /// Strings of up to 15 UTF-8 bytes are stored inline and returned as is;
    /// longer ones get new storage.
    private static func fresh(_ string: String) -> String {
        string.utf8.count <= 15 ? string : String(decoding: Array(string.utf8), as: UTF8.self)
    }

    /// Text content, or nil for protected or empty elements.
    public var text: String? {
        if case .text(let value) = content { value } else { nil }
    }
}
