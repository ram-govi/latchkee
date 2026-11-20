import Foundation
@testable import LatchkeeCore
import Testing

/// Opt-in generator for the Phase 4 memory measurement (design item 57, Goal 9).
///
///     LATCHKEE_LARGE_DB_PATH=/tmp/large.kdbx swift test --filter LargeDatabaseTests
///
/// Writes a database of 5,000 entries in 20 groups, each with a title, user name,
/// password, URL, 200 characters of notes, and two History versions, with the
/// password `test` and cheap Argon2. Open it in a Release build, unlock, wait
/// 10 seconds, and run `footprint Latchkee`; record `phys_footprint` in the design.
@Suite("Large database generator")
struct LargeDatabaseTests {
    static let outputPath = ProcessInfo.processInfo.environment["LATCHKEE_LARGE_DB_PATH"]
    static let groupCount = 20
    static let entriesPerGroup = 250

    @Test(.enabled(if: outputPath != nil))
    func writeLargeDatabase() async throws {
        let path = try #require(Self.outputPath)
        let fixture = try #require(FixtureCatalog.named("kxc-argon2d-aes.kdbx"))
        var document = try await FixtureCatalog.document(fixture)
        let meta = try #require(document.root.child(named: "Meta"))
        document.root = KDBXNode(name: "KeePassFile", children: [
            meta,
            KDBXNode(name: "Root", children: [Self.tree()]),
        ])

        let data = try await KDBX4Writer.serialize(document, key: CompositeKey(password: "test"),
                                                   settings: .init(kdf: KDBX4WriterTests.fastArgon2))
        try data.write(to: URL(fileURLWithPath: path))

        let reopened = try await KDBX4Reader.open(data: data, key: CompositeKey(password: "test"))
        let groups = try #require(reopened.root.node(at: ["Root", "Group"])).children(named: "Group")
        #expect(groups.count == Self.groupCount)
        #expect(groups.reduce(0) { $0 + $1.children(named: "Entry").count } == Self.groupCount * Self.entriesPerGroup)
    }

    @Test func generatedTreeHasTheMeasuredShape() {
        let root = Self.tree()
        let groups = root.children(named: "Group")
        #expect(groups.count == Self.groupCount)
        let entry = groups[0].children(named: "Entry")[0]
        #expect(entry.child(named: "History")?.children(named: "Entry").count == 2)
        let notes = entry.children(named: "String").first { $0.child(named: "Key")?.text == "Notes" }
        #expect(notes?.child(named: "Value")?.text?.count == 200)
    }

    // MARK: Builders

    static func tree() -> KDBXNode {
        var rng = SeededGenerator(seed: 5_000)
        let groups = (0..<groupCount).map { g in
            group("Group \(g + 1)", children: (0..<entriesPerGroup).map { e in
                entry(index: g * entriesPerGroup + e, using: &rng)
            })
        }
        return group("Large", children: groups)
    }

    static func group(_ name: String, children: [KDBXNode]) -> KDBXNode {
        KDBXNode(name: "Group", children: [
            text("UUID", uuid()),
            text("Name", name),
            text("IconID", "48"),
            times(),
            text("IsExpanded", "True"),
        ] + children)
    }

    static func entry(index: Int, using rng: inout SeededGenerator) -> KDBXNode {
        let id = uuid()
        func version(_ revision: Int) -> [KDBXNode] {
            [
                text("UUID", id),
                text("IconID", "0"),
                times(),
                field("Title", "Service \(index) r\(revision)"),
                field("UserName", "user\(index)@example.com"),
                protectedField("Password", using: &rng),
                field("URL", "https://service\(index).example.com/login"),
                field("Notes", notes(using: &rng)),
            ]
        }
        let history = KDBXNode(name: "History", children: [
            KDBXNode(name: "Entry", children: version(1)),
            KDBXNode(name: "Entry", children: version(2)),
        ])
        return KDBXNode(name: "Entry", children: version(3) + [history])
    }

    static func text(_ name: String, _ value: String) -> KDBXNode {
        KDBXNode(name: name, content: .text(value))
    }

    static func field(_ key: String, _ value: String) -> KDBXNode {
        KDBXNode(name: "String", children: [text("Key", key), text("Value", value)])
    }

    static func protectedField(_ key: String, using rng: inout SeededGenerator) -> KDBXNode {
        let password = (0..<20).map { _ in UInt8.random(in: 0x21...0x7E, using: &rng) }
        return KDBXNode(name: "String", children: [
            text("Key", key),
            KDBXNode(name: "Value", attributes: [.init(name: "Protected", value: "True")],
                     content: .protected(SecureBytes(copying: password))),
        ])
    }

    static func notes(using rng: inout SeededGenerator) -> String {
        let letters = Array("abcdefghijklmnopqrstuvwxyz ")
        return String((0..<200).map { _ in letters.randomElement(using: &rng)! })
    }

    static func uuid() -> String {
        withUnsafeBytes(of: UUID().uuid) { Data($0).base64EncodedString() }
    }

    /// KDBX 4 time: base64 of little-endian Int64 seconds since 0001-01-01.
    static func times() -> KDBXNode {
        let seconds = Int64(Date().timeIntervalSince1970) + 62_135_596_800
        let value = Data(seconds.littleEndianBytes).base64EncodedString()
        return KDBXNode(name: "Times", children: [
            "CreationTime", "LastModificationTime", "LastAccessTime", "ExpiryTime", "LocationChanged",
        ].map { text($0, value) } + [text("Expires", "False"), text("UsageCount", "0")])
    }
}
