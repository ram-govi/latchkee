import Foundation

/// Parses the KDBX 4 XML document into an `KDBXNode` tree (design item 23).
///
/// - External entities are never resolved, and any DTD declaration (entities,
///   elements, attributes, notations) aborts parsing: KeePass files have none,
///   so this closes XXE and entity-expansion attacks.
/// - Elements with `Protected="True"` hold base64 text that is XORed with the
///   inner stream in document order and stored as `SecureBytes`.
/// - Nesting deeper than `maxDepth` is rejected.
/// - Comments and processing instructions are dropped.
enum KDBX4XMLParser {
    static let maxDepth = 256

    static func parse(_ payload: [UInt8], from offset: Int, innerHeader: InnerHeader) throws(KDBXError) -> KDBXNode {
        guard offset <= payload.count else { throw .corruptPayload("XML offset beyond payload") }
        if prologHasDoctype(payload, from: offset) { throw dtdError }
        let builder = TreeBuilder(stream: try InnerStream(cipher: innerHeader.streamCipher, key: innerHeader.streamKey))
        defer { builder.wipeStream() }

        // Parse the payload in place: a `Data` copy of the XML would be another
        // plaintext buffer as large as the document (design item 57).
        let (ok, line) = payload.withUnsafeBytes { raw -> (Bool, Int) in
            let xml = UnsafeRawBufferPointer(rebasing: raw[offset...])
            let data = xml.baseAddress.map {
                Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: $0), count: xml.count, deallocator: .none)
            } ?? Data()
            let parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            parser.shouldProcessNamespaces = false
            parser.delegate = builder
            let ok = parser.parse()
            return (ok, parser.lineNumber)
        }

        if let error = builder.error { throw error }
        guard ok else { throw .malformedXML(line: line) }
        guard let root = builder.root else { throw .malformedXML(line: line) }
        guard root.name == "KeePassFile" else {
            throw .corruptPayload("XML root element is \(root.name), expected KeePassFile")
        }
        return root
    }

    static let dtdError = KDBXError.corruptPayload("XML contains a document type declaration, which KeePass files never use")

    /// True if a `<!DOCTYPE` appears before the root element. `XMLParser` does not
    /// report every DTD declaration to its delegate (external entity declarations
    /// pass silently), so the prolog is checked here first. It may only contain
    /// whitespace, a BOM, the XML declaration, processing instructions, and comments.
    static func prologHasDoctype(_ bytes: [UInt8], from offset: Int) -> Bool {
        func matches(_ literal: String, at index: Int) -> Bool {
            let pattern = Array(literal.utf8)
            return index + pattern.count <= bytes.count && Array(bytes[index..<index + pattern.count]) == pattern
        }
        func skip(past terminator: String, from index: Int) -> Int? {
            let pattern = Array(terminator.utf8)
            var i = index
            while i + pattern.count <= bytes.count {
                if Array(bytes[i..<i + pattern.count]) == pattern { return i + pattern.count }
                i += 1
            }
            return nil
        }
        var i = offset
        if matches("\u{FEFF}", at: i) { i += 3 }
        while i < bytes.count {
            switch bytes[i] {
            case 0x20, 0x09, 0x0A, 0x0D:
                i += 1
            case UInt8(ascii: "<"):
                if matches("<?", at: i) {
                    guard let next = skip(past: "?>", from: i + 2) else { return false }
                    i = next
                } else if matches("<!--", at: i) {
                    guard let next = skip(past: "-->", from: i + 4) else { return false }
                    i = next
                } else {
                    return matches("<!DOCTYPE", at: i)
                }
            default:
                return false
            }
        }
        return false
    }
}

private final class TreeBuilder: NSObject, XMLParserDelegate {
    private struct Frame {
        var name: String
        var attributes: [KDBXNode.Attribute]
        var children: [KDBXNode] = []
        var text = ""
        var isProtected: Bool
    }

    private var stream: InnerStream
    private var stack: [Frame] = []
    /// One native copy of each element and attribute name. `XMLParser` hands
    /// names over as bridged `NSString`s, one object per element; a native
    /// name of up to 15 UTF-8 bytes is stored inline in the `String`, and the
    /// longer ones (`LastModificationTime`, ...) are shared through this table.
    private var names: [String: String] = [:]
    private(set) var root: KDBXNode?
    private(set) var error: KDBXError?

    init(stream: InnerStream) {
        self.stream = stream
    }

    private func intern(_ name: String) -> String {
        if let known = names[name] { return known }
        let native = Self.native(name)
        names[native] = native
        return native
    }

    /// A native Swift copy of a string `XMLParser` produced, so it holds no
    /// bridged `NSString` (small strings need no allocation at all).
    private static func native(_ string: String) -> String {
        String(decoding: string.utf8, as: UTF8.self)
    }

    func wipeStream() {
        stream.wipe()
    }

    private func fail(_ parser: XMLParser, _ error: KDBXError) {
        if self.error == nil { self.error = error }
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard error == nil else { return }
        guard stack.count < KDBX4XMLParser.maxDepth else {
            return fail(parser, .corruptPayload("XML nested deeper than \(KDBX4XMLParser.maxDepth) levels"))
        }
        let attributes = attributeDict
            .map { KDBXNode.Attribute(name: intern($0.key), value: Self.native($0.value)) }
            .sorted { $0.name < $1.name }
        let isProtected = attributeDict["Protected"]?.caseInsensitiveCompare("True") == .orderedSame
        stack.append(Frame(name: intern(elementName), attributes: attributes, isProtected: isProtected))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard error == nil, !stack.isEmpty else { return }
        stack[stack.count - 1].text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard error == nil, !stack.isEmpty else { return }
        guard let string = String(data: CDATABlock, encoding: .utf8) else {
            return fail(parser, .malformedXML(line: parser.lineNumber))
        }
        stack[stack.count - 1].text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard error == nil, var frame = stack.popLast() else { return }
        let content: KDBXNode.Content
        if !frame.children.isEmpty {
            guard frame.text.allSatisfy(\.isWhitespace) else {
                return fail(parser, .malformedXML(line: parser.lineNumber))
            }
            content = .none
        } else if frame.isProtected {
            let base64 = frame.text.filter { !$0.isWhitespace }
            guard var bytes = Data(base64Encoded: base64).map({ [UInt8]($0) }) else {
                return fail(parser, .malformedXML(line: parser.lineNumber))
            }
            do {
                try stream.apply(&bytes)
            } catch {
                return fail(parser, error)
            }
            content = .protected(SecureBytes(consuming: &bytes))
        } else {
            content = frame.text.isEmpty ? .none : .text(Self.native(frame.text))
        }
        frame.text = ""
        // Children were appended one by one, so the array may have up to twice
        // the capacity it needs; the tree keeps an exact-size copy.
        var children: [KDBXNode] = []
        if !frame.children.isEmpty {
            children.reserveCapacity(frame.children.count)
            children.append(contentsOf: frame.children)
            frame.children = []
        }
        // An entry's earlier versions are packed as soon as they are parsed, so
        // the full History tree never exists at once (design item 57).
        let node = frame.name == KDBXNode.packedElement && !children.isEmpty
            ? KDBXNode(name: frame.name, attributes: frame.attributes, packedChildren: PackedNodes(children), content: content)
            : KDBXNode(name: frame.name, attributes: frame.attributes, children: children, content: content)
        if stack.isEmpty {
            root = node
        } else {
            stack[stack.count - 1].children.append(node)
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if error == nil { error = .malformedXML(line: parser.lineNumber) }
    }

    // Any DTD content aborts parsing.
    private func rejectDTD(_ parser: XMLParser) {
        fail(parser, KDBX4XMLParser.dtdError)
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) { rejectDTD(parser) }
    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) { rejectDTD(parser) }
    func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) { rejectDTD(parser) }
    func parser(_ parser: XMLParser, foundAttributeDeclarationWithName attributeName: String, forElement elementName: String, type: String?, defaultValue: String?) { rejectDTD(parser) }
    func parser(_ parser: XMLParser, foundNotationDeclarationWithName name: String, publicID: String?, systemID: String?) { rejectDTD(parser) }
    func parser(_ parser: XMLParser, foundUnparsedEntityDeclarationWithName name: String, publicID: String?, systemID: String?, notationName: String?) { rejectDTD(parser) }
    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? {
        rejectDTD(parser)
        return nil
    }
}
