import CryptoKit
import Foundation
import Testing
@testable import LatchkeeCore

extension KDBXNode {
    /// Value node of the entry `<String>` whose `<Key>` is `key`.
    func entryValue(_ key: String) -> KDBXNode? {
        children(named: "String").first { $0.child(named: "Key")?.text == key }?.child(named: "Value")
    }
}

@Suite("KDBX4 XML parser")
struct KDBX4XMLParserTests {
    static let innerKey = [UInt8](repeating: 0x3C, count: 64)
    static let inner: InnerHeader = {
        let bytes: [UInt8] = [1] + Int32(4).littleEndianBytes + UInt32(3).littleEndianBytes
            + [2] + Int32(64).littleEndianBytes + innerKey + [0] + Int32(0).littleEndianBytes
        return try! InnerHeader(parsing: bytes)
    }()

    /// Encrypts values in order with the same inner stream, as a writer would.
    static func protect(_ values: [String]) throws -> [String] {
        var stream = try InnerStream(cipher: .chaCha20, key: SecureBytes(copying: innerKey))
        return try values.map { value throws(KDBXError) in
            var bytes = Array(value.utf8)
            try stream.apply(&bytes)
            return Data(bytes).base64EncodedString()
        }
    }

    static func parse(_ xml: String) throws(KDBXError) -> KDBXNode {
        try KDBX4XMLParser.parse(Array(xml.utf8), from: 0, innerHeader: inner)
    }

    static func plain(_ node: KDBXNode?) -> String? {
        guard case .protected(let secret)? = node?.content else { return nil }
        return String(decoding: secret.unsafeCopy(), as: UTF8.self)
    }

    // MARK: Real KeePassXC file

    @Test func realFixtureParses() throws {
        let inner = try InnerHeader(parsing: RealFixture.payload)
        let root = try KDBX4XMLParser.parse(RealFixture.payload, from: inner.xmlOffset, innerHeader: inner)

        #expect(root.name == "KeePassFile")
        #expect(root.node(at: ["Meta", "Generator"])?.text == "KeePassXC")
        #expect(root.node(at: ["Meta", "DatabaseName"])?.text == "Test")

        let entry = try #require(root.node(at: ["Root", "Group", "Entry"]))
        #expect(entry.entryValue("Title")?.text == "google.com")
        #expect(entry.entryValue("UserName")?.text == "ramprasadg")
        #expect(entry.entryValue("URL")?.text == "google.com")

        // The dummy password is compared by hash so it does not appear in the source.
        let password = try #require(entry.entryValue("Password"))
        #expect(password.attribute("Protected") == "True")
        guard case .protected(let secret) = password.content else {
            Issue.record("password is not protected: \(password.content)")
            return
        }
        #expect(secret.count == 23)
        #expect(Array(SHA256.hash(data: secret.unsafeCopy()))
                == hex("da2dbd8f847ed540bfdffe37cca09430ecfd26911267e450efd2d78a817f6d01"))
    }

    // MARK: Protected values

    @Test func decryptsProtectedValuesInDocumentOrder() throws {
        let p = try Self.protect(["first", "", "third (history)", "fourth ✓"])
        let root = try Self.parse("""
        <?xml version="1.0" encoding="utf-8" standalone="yes"?>
        <KeePassFile><Root><Group>
          <Entry>
            <String><Key>Password</Key><Value Protected="True">\(p[0])</Value></String>
            <String><Key>PIN</Key><Value Protected="True">\(p[1])</Value></String>
            <History><Entry>
              <String><Key>Password</Key><Value Protected="True">\(p[2])</Value></String>
            </Entry></History>
          </Entry>
          <Entry><String><Key>Password</Key><Value Protected="True">\(p[3])</Value></String></Entry>
        </Group></Root></KeePassFile>
        """)
        let entries = try #require(root.node(at: ["Root", "Group"])).children(named: "Entry")
        #expect(Self.plain(entries[0].entryValue("Password")) == "first")
        #expect(Self.plain(entries[0].entryValue("PIN")) == "")
        #expect(Self.plain(entries[0].node(at: ["History", "Entry"])?.entryValue("Password")) == "third (history)")
        #expect(Self.plain(entries[1].entryValue("Password")) == "fourth ✓")
    }

    @Test func invalidBase64IsMalformed() {
        #expect(throws: KDBXError.malformedXML(line: 1)) {
            try Self.parse(#"<KeePassFile><Value Protected="True">not base64!</Value></KeePassFile>"#)
        }
    }

    @Test func salsa20IsNotSupportedYet() throws {
        let bytes: [UInt8] = [1] + Int32(4).littleEndianBytes + UInt32(2).littleEndianBytes
            + [2] + Int32(32).littleEndianBytes + [UInt8](repeating: 1, count: 32) + [0] + Int32(0).littleEndianBytes
        let salsa = try InnerHeader(parsing: bytes)
        #expect(throws: KDBXError.corruptPayload("Salsa20 inner stream is not supported yet")) {
            try KDBX4XMLParser.parse(Array("<KeePassFile/>".utf8), from: 0, innerHeader: salsa)
        }
    }

    // MARK: Text and structure

    @Test func keepsTextEntitiesCDATAAndWhitespace() throws {
        let root = try Self.parse("""
        <KeePassFile><Notes>  a &amp; b &lt;c&gt;
        line 2  </Notes><Raw><![CDATA[<not markup>]]></Raw><Empty/><Blank></Blank></KeePassFile>
        """)
        #expect(root.child(named: "Notes")?.text == "  a & b <c>\nline 2  ")
        #expect(root.child(named: "Raw")?.text == "<not markup>")
        #expect(root.child(named: "Empty")?.content == KDBXNode.Content.none)
        #expect(root.child(named: "Blank")?.content == KDBXNode.Content.none)
    }

    @Test func attributesAreSortedByName() throws {
        let root = try Self.parse(#"<KeePassFile><Value Ref="0" ProtectInMemory="True" Alpha="x"/></KeePassFile>"#)
        #expect(root.child(named: "Value")?.attributes.map(\.name) == ["Alpha", "ProtectInMemory", "Ref"])
    }

    @Test func mixedContentIsMalformed() {
        #expect(throws: KDBXError.self) {
            try Self.parse("<KeePassFile>text<Child/></KeePassFile>")
        }
    }

    @Test func wrongRootIsRejected() {
        #expect(throws: KDBXError.corruptPayload("XML root element is Other, expected KeePassFile")) {
            try Self.parse("<Other/>")
        }
    }

    @Test func malformedXMLIsRejected() {
        #expect(throws: KDBXError.self) { try Self.parse("<KeePassFile><Unclosed></KeePassFile>") }
        #expect(throws: KDBXError.self) { try Self.parse("") }
    }

    @Test func deepNestingIsRejected() {
        let depth = KDBX4XMLParser.maxDepth + 1
        let xml = "<KeePassFile>" + String(repeating: "<a>", count: depth) + String(repeating: "</a>", count: depth) + "</KeePassFile>"
        #expect(throws: KDBXError.corruptPayload("XML nested deeper than 256 levels")) { try Self.parse(xml) }
    }

    // MARK: DTD / XXE

    static let dtdError = KDBXError.corruptPayload("XML contains a document type declaration, which KeePass files never use")

    @Test func externalEntityIsRejected() {
        #expect(throws: Self.dtdError) {
            try Self.parse("""
            <?xml version="1.0"?>
            <!DOCTYPE KeePassFile [<!ENTITY xxe SYSTEM "file:///etc/passwd">]>
            <KeePassFile><Notes>&xxe;</Notes></KeePassFile>
            """)
        }
    }

    @Test func entityExpansionIsRejected() {
        #expect(throws: Self.dtdError) {
            try Self.parse("""
            <?xml version="1.0"?>
            <!DOCTYPE KeePassFile [
              <!ENTITY a "aaaaaaaaaa">
              <!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">
              <!ENTITY c "&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;">
            ]>
            <KeePassFile><Notes>&c;</Notes></KeePassFile>
            """)
        }
    }

    @Test func doctypeAfterCommentsAndDeclarationIsRejected() {
        #expect(throws: Self.dtdError) {
            try Self.parse("\u{FEFF}<?xml version=\"1.0\"?>\n<!-- note -->\n<?pi x?>\n<!DOCTYPE KeePassFile SYSTEM \"http://example.invalid/x.dtd\"><KeePassFile/>")
        }
    }

    @Test func doctypeTextInsideContentIsAllowed() throws {
        let root = try Self.parse("<KeePassFile><Notes>&lt;!DOCTYPE html&gt;</Notes></KeePassFile>")
        #expect(root.child(named: "Notes")?.text == "<!DOCTYPE html>")
    }

    @Test func elementDeclarationIsRejected() {
        #expect(throws: Self.dtdError) {
            try Self.parse(#"<!DOCTYPE KeePassFile [<!ELEMENT KeePassFile ANY>]><KeePassFile/>"#)
        }
    }
}

@Suite("SecureBytes")
struct SecureBytesTests {
    @Test func copiesAndCompares() {
        let a = SecureBytes(copying: [1, 2, 3])
        #expect(a.count == 3)
        #expect(a.unsafeCopy() == [1, 2, 3])
        #expect(a == SecureBytes(copying: [1, 2, 3]))
        #expect(a != SecureBytes(copying: [1, 2, 4]))
        #expect(a != SecureBytes(copying: [1, 2]))
    }

    @Test func consumingZeroesTheSource() {
        var source: [UInt8] = [9, 9, 9]
        let secret = SecureBytes(consuming: &source)
        #expect(source == [0, 0, 0])
        #expect(secret.unsafeCopy() == [9, 9, 9])
    }

    @Test func wipeZeroes() {
        let secret = SecureBytes(copying: [5, 6, 7])
        secret.wipe()
        #expect(secret.unsafeCopy() == [0, 0, 0])
    }

    @Test func emptyIsAllowed() {
        let empty = SecureBytes(count: 0)
        #expect(empty.unsafeCopy().isEmpty)
        empty.wipe()
    }
}
