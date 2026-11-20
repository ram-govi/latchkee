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

    public var name: String
    /// Sorted by name: `XMLParser` reports attributes without their source order.
    public var attributes: [Attribute]
    public var children: [KDBXNode]
    public var content: Content

    public init(name: String, attributes: [Attribute] = [], children: [KDBXNode] = [], content: Content = .none) {
        self.name = name
        self.attributes = attributes
        self.children = children
        self.content = content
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

    /// A deep copy with exact-size arrays and freshly allocated strings
    /// (protected values are shared, not copied). Parsing interleaves the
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
        var children: [KDBXNode] = []
        if !self.children.isEmpty {
            children.reserveCapacity(self.children.count)
            for child in self.children { children.append(child.compacted(sharingNames: &names)) }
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
