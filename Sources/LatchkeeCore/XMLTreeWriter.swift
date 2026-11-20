import Foundation

/// Writes the node tree back to KDBX XML (design item 24).
///
/// - Elements and attributes are written in the tree's order; nodes the app
///   doesn't understand are written unchanged, so other clients' data survives.
/// - Text is escaped (`& < > " '`, plus CR and, in attributes, tab and LF as
///   character references so parsing gives back the same string). Control
///   characters that XML 1.0 forbids throw instead of producing invalid XML.
/// - Protected values are XORed with the inner stream in document order and
///   base64-encoded here; the plaintext never becomes a `String`.
/// - Indentation is tabs, as KeePass writes. The parser ignores whitespace
///   between child elements, so it doesn't change the tree.
enum XMLTreeWriter {
    static let declaration = #"<?xml version="1.0" encoding="utf-8" standalone="yes"?>"#

    static func write(_ root: KDBXNode, innerHeader: InnerHeader) throws(KDBXError) -> [UInt8] {
        var writer = Writer(stream: try InnerStream(cipher: innerHeader.streamCipher, key: innerHeader.streamKey))
        defer { writer.stream.wipe() }
        writer.append(declaration)
        writer.append("\n")
        try writer.write(root, depth: 0)
        writer.append("\n")
        return writer.output
    }

    private struct Writer {
        var stream: InnerStream
        var output: [UInt8] = []

        init(stream: InnerStream) {
            self.stream = stream
            output.reserveCapacity(1 << 20)
        }

        mutating func append(_ text: String) {
            output.append(contentsOf: text.utf8)
        }

        mutating func write(_ node: KDBXNode, depth: Int) throws(KDBXError) {
            append(String(repeating: "\t", count: depth))
            append("<")
            append(node.name)

            var attributes = node.attributes
            if case .protected = node.content,
               !attributes.contains(where: { $0.name == "Protected" }) {
                attributes.append(.init(name: "Protected", value: "True"))
            }
            for attribute in attributes {
                append(" ")
                append(attribute.name)
                append("=\"")
                append(try Self.escape(attribute.value, inAttribute: true, element: node.name))
                append("\"")
            }

            if !node.children.isEmpty {
                append(">\n")
                for child in node.children { try write(child, depth: depth + 1) }
                append(String(repeating: "\t", count: depth))
            } else {
                switch node.content {
                case .none:
                    append("/>\n")
                    return
                case .text(let text):
                    append(">")
                    append(try Self.escape(text, inAttribute: false, element: node.name))
                case .protected(let secret):
                    append(">")
                    // Copy, then XOR in place: the buffer holds ciphertext from here on.
                    var bytes = secret.withUnsafeBytes { Array($0) }
                    try stream.apply(&bytes)
                    append(Data(bytes).base64EncodedString())
                }
            }
            append("</")
            append(node.name)
            append(">\n")
        }

        static func escape(_ text: String, inAttribute: Bool, element: String) throws(KDBXError) -> String {
            var out = ""
            out.reserveCapacity(text.utf8.count)
            for scalar in text.unicodeScalars {
                switch scalar {
                case "&": out += "&amp;"
                case "<": out += "&lt;"
                case ">": out += "&gt;"
                case "\"": out += "&quot;"
                case "'": out += "&apos;"
                case "\r": out += "&#13;"
                case "\n": out += inAttribute ? "&#10;" : "\n"
                case "\t": out += inAttribute ? "&#9;" : "\t"
                default:
                    guard isAllowed(scalar) else { throw .unwritableCharacter(element: element) }
                    out.unicodeScalars.append(scalar)
                }
            }
            return out
        }

        /// XML 1.0 `Char`: #x9 | #xA | #xD | [#x20-#xD7FF] | [#xE000-#xFFFD] | [#x10000-#x10FFFF].
        static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
            switch scalar.value {
            case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: true
            default: false
            }
        }
    }
}
