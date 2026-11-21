/// A list of nodes stored as one `SecureBytes` buffer instead of a tree
/// (design item 57, Question 8).
///
/// An entry's `History` holds full copies of earlier versions and makes up
/// most of the nodes in a typical database, but it is read only when the entry
/// is edited, its versions are counted, or the database is saved. Packing it
/// costs one allocation per entry instead of one per node. Protected values
/// stay inside the `SecureBytes`, so they are wiped when the last copy of the
/// tree is released, as before.
///
/// Encoding (deterministic, so equal lists give equal bytes):
///
///     list    := count node*
///     node    := string(name) count (string(name) string(value))* content count node*
///     content := 0x00 | 0x01 string | 0x02 count bytes
///     string  := count utf8
///     count   := unsigned LEB128
final class PackedNodes: Sendable {
    let bytes: SecureBytes
    let count: Int

    init(_ nodes: [KDBXNode]) {
        var measure = Measure()
        Self.encode(nodes, into: &measure)
        count = nodes.count
        bytes = SecureBytes(count: measure.count) { (buffer: UnsafeMutableRawBufferPointer) in
            var writer = BufferWriter(buffer: buffer)
            Self.encode(nodes, into: &writer)
            precondition(writer.offset == buffer.count, "PackedNodes size mismatch")
        }
    }

    func unpack() -> [KDBXNode] {
        bytes.withUnsafeBytes { buffer in
            var reader = BufferReader(buffer: buffer)
            let nodes = reader.nodes()
            precondition(reader.offset == buffer.count, "PackedNodes trailing bytes")
            return nodes
        }
    }

    static func == (lhs: PackedNodes, rhs: PackedNodes) -> Bool {
        lhs === rhs || (lhs.count == rhs.count && lhs.bytes == rhs.bytes)
    }

    // MARK: Encoding

    private protocol Sink {
        mutating func byte(_ value: UInt8)
        mutating func bytes(_ value: UnsafeRawBufferPointer)
    }

    private struct Measure: Sink {
        var count = 0
        mutating func byte(_ value: UInt8) { count += 1 }
        mutating func bytes(_ value: UnsafeRawBufferPointer) { count += value.count }
    }

    private struct BufferWriter: Sink {
        let buffer: UnsafeMutableRawBufferPointer
        var offset = 0
        mutating func byte(_ value: UInt8) {
            buffer[offset] = value
            offset += 1
        }
        mutating func bytes(_ value: UnsafeRawBufferPointer) {
            guard !value.isEmpty else { return }
            UnsafeMutableRawBufferPointer(rebasing: buffer[offset..<offset + value.count]).copyMemory(from: value)
            offset += value.count
        }
    }

    private static func encode<S: Sink>(_ nodes: [KDBXNode], into sink: inout S) {
        encodeCount(nodes.count, into: &sink)
        for node in nodes { encode(node, into: &sink) }
    }

    private static func encode<S: Sink>(_ node: KDBXNode, into sink: inout S) {
        encode(node.name, into: &sink)
        encodeCount(node.attributes.count, into: &sink)
        for attribute in node.attributes {
            encode(attribute.name, into: &sink)
            encode(attribute.value, into: &sink)
        }
        switch node.content {
        case .none:
            sink.byte(0)
        case .text(let text):
            sink.byte(1)
            encode(text, into: &sink)
        case .protected(let secret):
            sink.byte(2)
            encodeCount(secret.count, into: &sink)
            secret.withUnsafeBytes { sink.bytes($0) }
        }
        encode(node.children, into: &sink)
    }

    private static func encode<S: Sink>(_ string: String, into sink: inout S) {
        var string = string
        string.withUTF8 { utf8 in
            encodeCount(utf8.count, into: &sink)
            sink.bytes(UnsafeRawBufferPointer(utf8))
        }
    }

    private static func encodeCount<S: Sink>(_ value: Int, into sink: inout S) {
        var value = UInt(value)
        repeat {
            let low = UInt8(value & 0x7F)
            value >>= 7
            sink.byte(value == 0 ? low : low | 0x80)
        } while value != 0
    }

    // MARK: Decoding

    private struct BufferReader {
        let buffer: UnsafeRawBufferPointer
        var offset = 0

        mutating func byte() -> UInt8 {
            defer { offset += 1 }
            return buffer[offset]
        }

        mutating func count() -> Int {
            var value: UInt = 0
            var shift: UInt = 0
            while true {
                let next = byte()
                value |= UInt(next & 0x7F) << shift
                if next & 0x80 == 0 { return Int(value) }
                shift += 7
            }
        }

        mutating func slice(_ length: Int) -> UnsafeRawBufferPointer {
            precondition(length <= buffer.count - offset, "PackedNodes truncated")
            defer { offset += length }
            return UnsafeRawBufferPointer(rebasing: buffer[offset..<offset + length])
        }

        mutating func string() -> String {
            String(decoding: slice(count()), as: UTF8.self)
        }

        mutating func nodes() -> [KDBXNode] {
            let n = count()
            var nodes: [KDBXNode] = []
            nodes.reserveCapacity(n)
            for _ in 0..<n { nodes.append(node()) }
            return nodes
        }

        mutating func node() -> KDBXNode {
            let name = string()
            let attributeCount = count()
            var attributes: [KDBXNode.Attribute] = []
            attributes.reserveCapacity(attributeCount)
            for _ in 0..<attributeCount {
                let attributeName = string()
                attributes.append(.init(name: attributeName, value: string()))
            }
            let content: KDBXNode.Content
            switch byte() {
            case 0:
                content = .none
            case 1:
                content = .text(string())
            case 2:
                let secret = slice(count())
                content = .protected(SecureBytes(count: secret.count) { (out: UnsafeMutableRawBufferPointer) in
                    if !secret.isEmpty { out.copyMemory(from: secret) }
                })
            default:
                preconditionFailure("PackedNodes: unknown content tag")
            }
            return KDBXNode(name: name, attributes: attributes, children: nodes(), content: content)
        }
    }
}
