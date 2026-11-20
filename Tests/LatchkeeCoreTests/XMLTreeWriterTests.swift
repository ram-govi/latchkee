import Foundation
@testable import LatchkeeCore
import Testing

@Suite("XML tree writer")
struct XMLTreeWriterTests {
    let inner = InnerHeader(streamCipher: .chaCha20, streamKey: SecureBytes(copying: [UInt8](repeating: 7, count: 64)),
                            binaries: [], unknownFields: [], xmlOffset: 0)

    private func roundTrip(_ root: KDBXNode, with header: InnerHeader? = nil) throws -> KDBXNode {
        let header = header ?? inner
        let xml = try XMLTreeWriter.write(root, innerHeader: header)
        return try KDBX4XMLParser.parse(xml, from: 0, innerHeader: header)
    }

    private func file(_ children: [KDBXNode]) -> KDBXNode {
        KDBXNode(name: "KeePassFile", children: [KDBXNode(name: "Root", children: children)])
    }

    @Test func fixtureTreeSurvivesRoundTrip() async throws {
        let document = try await KDBX4Reader.open(data: CompositeKeyTests.fixture("kxc-argon2d-aes.kdbx"),
                                                  key: CompositeKey(password: "test"))
        #expect(try roundTrip(document.root, with: document.innerHeader) == document.root)
    }

    @Test func newStreamKeyReEncryptsProtectedValues() async throws {
        let document = try await KDBX4Reader.open(data: CompositeKeyTests.fixture("kxc-argon2d-aes.kdbx"),
                                                  key: CompositeKey(password: "test"))
        var fresh = document.innerHeader
        fresh.streamKey = SecureBytes(copying: [UInt8](repeating: 0x42, count: 64))
        let original = try XMLTreeWriter.write(document.root, innerHeader: document.innerHeader)
        let rekeyed = try XMLTreeWriter.write(document.root, innerHeader: fresh)
        #expect(original != rekeyed)
        #expect(try KDBX4XMLParser.parse(rekeyed, from: 0, innerHeader: fresh) == document.root)
    }

    @Test func plaintextOfProtectedValuesIsNotWritten() throws {
        let secret = "correct horse battery staple"
        let root = file([KDBXNode(name: "Value", content: .protected(SecureBytes(copying: Array(secret.utf8))))])
        let xml = try XMLTreeWriter.write(root, innerHeader: inner)
        let text = String(decoding: xml, as: UTF8.self)
        #expect(!text.contains(secret))
        #expect(text.contains(#"<Value Protected="True">"#))
    }

    @Test func protectedFlagIsAddedWhenMissing() throws {
        let root = file([KDBXNode(name: "Value", content: .protected(SecureBytes(copying: Array("x".utf8))))])
        let parsed = try roundTrip(root)
        let value = try #require(parsed.node(at: ["Root", "Value"]))
        #expect(value.attribute("Protected") == "True")
        #expect(value.content == .protected(SecureBytes(copying: Array("x".utf8))))
    }

    @Test func escapingRoundTrips() throws {
        let tricky = "a & b < c > d \"e\" 'f'\r\nline\ttab ü 🔑 ]]>"
        let root = file([
            KDBXNode(name: "Notes", content: .text(tricky)),
            KDBXNode(name: "Item", attributes: [.init(name: "Key", value: "x\"y'\n\t<&>")]),
        ])
        #expect(try roundTrip(root) == root)
    }

    @Test func emptyProtectedValueRoundTrips() throws {
        let root = file([KDBXNode(name: "Value", attributes: [.init(name: "Protected", value: "True")],
                                  content: .protected(SecureBytes(count: 0)))])
        #expect(try roundTrip(root) == root)
    }

    @Test(arguments: ["\u{0}", "\u{1}", "\u{B}", "\u{1F}", "\u{FFFE}"])
    func forbiddenControlCharactersThrow(_ character: String) {
        let root = file([KDBXNode(name: "Title", content: .text("bad\(character)value"))])
        #expect(throws: KDBXError.unwritableCharacter(element: "Title")) {
            try XMLTreeWriter.write(root, innerHeader: inner)
        }
    }

    @Test func startsWithDeclarationAndUsesTabs() throws {
        let xml = try XMLTreeWriter.write(file([KDBXNode(name: "Group")]), innerHeader: inner)
        let text = String(decoding: xml, as: UTF8.self)
        #expect(text.hasPrefix(XMLTreeWriter.declaration + "\n<KeePassFile>\n\t<Root>\n\t\t<Group/>\n"))
    }
}
