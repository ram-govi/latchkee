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

    /// Text content, or nil for protected or empty elements.
    public var text: String? {
        if case .text(let value) = content { value } else { nil }
    }
}
