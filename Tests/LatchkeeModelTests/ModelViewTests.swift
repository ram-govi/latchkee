import CryptoKit
import Foundation
import Testing
@testable import LatchkeeCore
@testable import LatchkeeModel

/// Builds a vault from XML text, encrypting `{{P:value}}` markers as protected values.
enum SyntheticVault {
    static let innerKey = [UInt8](repeating: 0x3C, count: 64)

    static func make(_ xml: String, binaries: [[UInt8]] = [], minorVersion: UInt16 = 1) throws -> Vault {
        var stream = try InnerStream(cipher: .chaCha20, key: SecureBytes(copying: innerKey))
        var text = xml
        while let range = text.range(of: #"\{\{P:([^}]*)\}\}"#, options: .regularExpression) {
            var bytes = Array(text[range].dropFirst(4).dropLast(2).utf8)
            try stream.apply(&bytes)
            text.replaceSubrange(range, with: Data(bytes).base64EncodedString())
        }
        var innerBytes: [UInt8] = [1] + Int32(4).littleEndianBytes + UInt32(3).littleEndianBytes
            + [2] + Int32(64).littleEndianBytes + innerKey
        for binary in binaries { innerBytes += [3] + Int32(binary.count + 1).littleEndianBytes + [0] + binary }
        innerBytes += [0] + Int32(0).littleEndianBytes
        let inner = try InnerHeader(parsing: innerBytes)
        // Compacted as `KDBX4Reader` does, so History is packed in every model test.
        let root = try KDBX4XMLParser.parse(Array(text.utf8), from: 0, innerHeader: inner).compacted()
        let header = try KDBX4Header(parsing: HeaderBytes.make(minor: minorVersion))
        return Vault(document: KDBX4Document(header: header, innerHeader: inner, root: root))
    }
}

/// A valid minimal KDBX 4 header so a `KDBX4Document` can be built in tests.
enum HeaderBytes {
    static let minimal = make(minor: 1)

    static func make(minor: UInt16) -> [UInt8] {
        var out = UInt32(0x9AA2_D903).littleEndianBytes + UInt32(0xB54B_FB67).littleEndianBytes
            + minor.littleEndianBytes + UInt16(4).littleEndianBytes
        func field(_ id: UInt8, _ value: [UInt8]) { out += [id] + UInt32(value.count).littleEndianBytes + value }
        let kdf = VariantDictionary(entries: [
            .init(key: "$UUID", value: .bytes(KDFParameters.aesKDFUUID.bytes)),
            .init(key: "R", value: .uint64(1)),
            .init(key: "S", value: .bytes([UInt8](repeating: 1, count: 32))),
        ])
        field(2, PayloadCipher.aesUUID.bytes)
        field(3, UInt32(1).littleEndianBytes)
        field(4, [UInt8](repeating: 2, count: 32))
        field(7, [UInt8](repeating: 3, count: 16))
        field(11, kdf.serialize())
        field(0, [])
        return out + Array(SHA256.hash(data: out)) + [UInt8](repeating: 0, count: 32)
    }
}

@Suite("Model views")
struct ModelViewTests {
    static let entryID = "EjRWeJq83vARIjNEVWZ3iA=="  // 12345678-9ABC-DEF0-1122-334455667788
    static let binID = "AAAAAAAAAAAAAAAAAAAAAQ=="

    static let xml = """
    <KeePassFile>
      <Meta>
        <Generator>Tests</Generator><DatabaseName>Sample</DatabaseName>
        <HistoryMaxItems>10</HistoryMaxItems><HistoryMaxSize>6291456</HistoryMaxSize>
        <RecycleBinEnabled>True</RecycleBinEnabled><RecycleBinUUID>\(binID)</RecycleBinUUID>
      </Meta>
      <Root><Group>
        <UUID>AAAAAAAAAAAAAAAAAAAAAA==</UUID><Name>Root</Name><IconID>48</IconID>
        <Entry>
          <UUID>\(entryID)</UUID><IconID>0</IconID><Tags>work; mail,  personal ;</Tags>
          <Times>
            <CreationTime>APeRdw4AAAA=</CreationTime>
            <LastModificationTime>8OOQ4g4AAAA=</LastModificationTime>
            <ExpiryTime>APeRdw4AAAA=</ExpiryTime><Expires>True</Expires><UsageCount>3</UsageCount>
          </Times>
          <String><Key>Title</Key><Value>Mail</Value></String>
          <String><Key>UserName</Key><Value>alice</Value></String>
          <String><Key>Password</Key><Value Protected="True">{{P:hunter2}}</Value></String>
          <String><Key>URL</Key><Value>https://mail.example</Value></String>
          <String><Key>Notes</Key><Value>line 1
    line 2</Value></String>
          <String><Key>PIN</Key><Value Protected="True">{{P:1234}}</Value></String>
          <String><Key>Account</Key><Value>42</Value></String>
          <Binary><Key>scan.pdf</Key><Value Ref="1"/></Binary>
          <Binary><Key>broken.bin</Key><Value Ref="9"/></Binary>
          <History>
            <Entry>
              <UUID>\(entryID)</UUID>
              <String><Key>Title</Key><Value>Mail (old)</Value></String>
              <String><Key>Password</Key><Value Protected="True">{{P:hunter1}}</Value></String>
            </Entry>
          </History>
        </Entry>
        <Group>
          <UUID>AAAAAAAAAAAAAAAAAAAAAg==</UUID><Name>Banking</Name>
          <Entry>
            <UUID>AAAAAAAAAAAAAAAAAAAAAw==</UUID>
            <String><Key>Title</Key><Value>Bank</Value></String>
            <String><Key>Password</Key><Value>plain-pw</Value></String>
          </Entry>
          <Group>
            <UUID>AAAAAAAAAAAAAAAAAAAABA==</UUID><Name>Cards</Name>
            <Entry><UUID>AAAAAAAAAAAAAAAAAAAABQ==</UUID><String><Key>Title</Key><Value>Visa</Value></String></Entry>
          </Group>
        </Group>
        <Group>
          <UUID>\(binID)</UUID><Name>Recycle Bin</Name>
          <Entry><UUID>AAAAAAAAAAAAAAAAAAAABg==</UUID><String><Key>Title</Key><Value>Deleted</Value></String></Entry>
        </Group>
      </Group></Root>
    </KeePassFile>
    """

    static func vault() throws -> Vault {
        try SyntheticVault.make(xml, binaries: [[1, 2, 3], [UInt8](repeating: 0, count: 2048)])
    }

    static func string(_ secret: SecureBytes?) -> String? {
        secret.map { String(decoding: $0.unsafeCopy(), as: UTF8.self) }
    }

    @Test func vaultMetadata() throws {
        let vault = try Self.vault()
        #expect(vault.name == "Sample")
        #expect(vault.generator == "Tests")
        #expect(vault.historyMaxItems == 10)
        #expect(vault.historyMaxSize == 6_291_456)
        #expect(vault.recycleBinID == UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
    }

    @Test func groupTree() throws {
        let root = try #require(try Self.vault().rootGroup)
        #expect(root.name == "Root")
        #expect(root.iconID == 48)
        #expect(root.groups.map(\.name) == ["Banking", "Recycle Bin"])
        #expect(root.groups[0].groups.map(\.name) == ["Cards"])
        #expect(root.entries.map(\.title) == ["Mail"])
    }

    @Test func entryFields() throws {
        let entry = try #require(try Self.vault().rootGroup?.entries.first)
        #expect(entry.id == UUID(uuidString: "12345678-9ABC-DEF0-1122-334455667788"))
        #expect(entry.title == "Mail")
        #expect(entry.userName == "alice")
        #expect(entry.url == "https://mail.example")
        #expect(entry.notes == "line 1\nline 2")
        #expect(Self.string(entry.password) == "hunter2")
        #expect(entry.tags == ["work", "mail", "personal"])
        #expect(entry.field("Password")?.isProtected == true)
    }

    @Test func customFieldsKeepProtection() throws {
        let entry = try #require(try Self.vault().rootGroup?.entries.first)
        let fields = entry.customFields
        #expect(fields.map(\.key) == ["PIN", "Account"])
        guard case .protected(let pin) = fields[0].value else { Issue.record("PIN not protected"); return }
        #expect(Self.string(pin) == "1234")
        #expect(fields[1].value == .text("42"))
    }

    @Test func attachmentsResolveSizesFromPool() throws {
        let entry = try #require(try Self.vault().rootGroup?.entries.first)
        #expect(entry.attachments == [
            AttachmentMetadata(name: "scan.pdf", poolIndex: 1, size: 2048),
            AttachmentMetadata(name: "broken.bin", poolIndex: 9, size: nil),
        ])
    }

    @Test func historyEntries() throws {
        let entry = try #require(try Self.vault().rootGroup?.entries.first)
        #expect(entry.history.count == 1)
        #expect(entry.history[0].title == "Mail (old)")
        #expect(Self.string(entry.history[0].password) == "hunter1")
    }

    @Test func timesDecodeKDBX4BinaryFormat() throws {
        let entry = try #require(try Self.vault().rootGroup?.entries.first)
        let times = entry.times
        #expect(times.creation == Date(timeIntervalSince1970: 0))
        #expect(times.lastModification == Date(timeIntervalSince1970: 1_795_091_696))
        #expect(times.expires)
        #expect(times.usageCount == 3)
        #expect(times.isExpired(at: Date(timeIntervalSince1970: 10)))
    }

    @Test func timesAcceptISO8601() {
        #expect(KDBXValues.date("2026-11-19T12:34:56Z") == Date(timeIntervalSince1970: 1_795_091_696))
        #expect(KDBXValues.date("not a date") == nil)
        #expect(KDBXValues.date(nil) == nil)
    }

    @Test func unprotectedPasswordStillComesBackAsSecureBytes() throws {
        let bank = try #require(try Self.vault().rootGroup?.groups.first?.entries.first)
        #expect(bank.field("Password")?.isProtected == false)
        #expect(Self.string(bank.password) == "plain-pw")
    }

    @Test func pathsAddressTheSameNodes() throws {
        let vault = try Self.vault()
        let visa = try #require(vault.rootGroup?.groups.first?.groups.first?.entries.first)
        let node = visa.path.reduce(vault.document.root) { $0.children[$1] }
        #expect(node == visa.node)
        let old = try #require(vault.rootGroup?.entries.first?.history.first)
        #expect(old.path.reduce(vault.document.root) { $0.children[$1] } == old.node)
    }

    @Test func allEntriesSkipsRecycleBinAndHistory() throws {
        let vault = try Self.vault()
        #expect(vault.allEntries().map(\.entry.title) == ["Mail", "Bank", "Visa"])
        #expect(vault.allEntries(includeRecycleBin: true).map(\.entry.title) == ["Mail", "Bank", "Visa", "Deleted"])
        #expect(vault.allEntries().map(\.groupPath) == [["Root"], ["Root", "Banking"], ["Root", "Banking", "Cards"]])
    }

    @Test func entryLookupByID() throws {
        let vault = try Self.vault()
        #expect(vault.entry(id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!)?.title == "Visa")
        #expect(vault.entry(id: UUID(uuidString: "00000000-0000-0000-0000-000000000006")!)?.title == "Deleted")
        #expect(vault.entry(id: UUID()) == nil)
    }

    @Test func entryReferencesHoldNoSecrets() throws {
        let refs = try Self.vault().entryReferences()
        #expect(refs.map(\.title) == ["Mail", "Bank", "Visa"])
        #expect(refs[0].userName == "alice")
        #expect(refs[0].tags == ["work", "mail", "personal"])
        #expect(refs[2].groupPath == ["Root", "Banking", "Cards"])
        // EntryReference has no field that could hold a password.
        let labels = Mirror(reflecting: refs[0]).children.compactMap(\.label)
        #expect(Set(labels) == ["id", "title", "userName", "url", "tags", "groupPath", "iconID"])
    }

    @Test func recycleBinDisabledIncludesItsEntries() throws {
        let xml = Self.xml.replacingOccurrences(of: "<RecycleBinEnabled>True", with: "<RecycleBinEnabled>False")
        let vault = try SyntheticVault.make(xml)
        #expect(vault.recycleBinID == nil)
        #expect(vault.allEntries().count == 4)
    }

    // MARK: Real KeePassXC file

    @Test func realFixtureThroughModel() async throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("LatchkeeCoreTests/Fixtures/kxc-argon2d-aes.kdbx")
        let document = try await KDBX4Reader.open(data: Data(contentsOf: url), key: CompositeKey(password: "test"))
        let vault = Vault(document: document)
        #expect(vault.name == "Test")
        #expect(vault.generator == "KeePassXC")
        let refs = vault.entryReferences()
        #expect(refs.count == 1)
        #expect(refs.first?.title == "google.com")
        #expect(refs.first?.userName == "ramprasadg")
        let id = try #require(refs.first?.id)
        let entry = try #require(vault.entry(id: id))
        #expect(entry.password.map { Array(SHA256.hash(data: $0.unsafeCopy())) }
                == hex("da2dbd8f847ed540bfdffe37cca09430ecfd26911267e450efd2d78a817f6d01"))
        #expect(entry.times.creation != nil)
    }
}

func hex(_ string: String) -> [UInt8] {
    var bytes: [UInt8] = []
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        bytes.append(UInt8(string[index..<next], radix: 16)!)
        index = next
    }
    return bytes
}
