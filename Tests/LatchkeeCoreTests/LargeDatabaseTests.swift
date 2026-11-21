import Darwin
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

    /// Memory held by the opened document alone, for quick comparisons while
    /// changing the node tree (the app measurement above stays the gate):
    ///
    ///     LATCHKEE_LARGE_DB_MEASURE=/tmp/large.kdbx swift test -c release -Xswiftc -enable-testing --filter treeMemory
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LATCHKEE_LARGE_DB_MEASURE"] != nil))
    func treeMemory() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["LATCHKEE_LARGE_DB_MEASURE"])
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let key = try CompositeKey(password: "test")
        malloc_zone_pressure_relief(nil, 0)
        let before = Self.physFootprint()
        let heapBefore = Self.mallocInUse()
        let document = try await KDBX4Reader.open(data: data, key: key)
        malloc_zone_pressure_relief(nil, 0)
        let after = Self.physFootprint()
        let heap = Self.mallocInUse() - heapBefore
        print("LARGE_DB tree malloc: \(heap / 1_048_576) MB, footprint: \((after - before) / 1_048_576) MB "
              + "(process \(after / 1_048_576) MB, \(Self.nodeCount(document.root)) nodes)")
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        print("LARGE_DB malloc allocated \(stats.size_allocated / 1_048_576) MB, in use \(stats.size_in_use / 1_048_576) MB, "
              + "node stride \(MemoryLayout<KDBXNode>.stride) B")
        if let pause = ProcessInfo.processInfo.environment["LATCHKEE_LARGE_DB_PAUSE"].flatMap(UInt64.init) {
            print("LARGE_DB pid \(getpid()), pausing \(pause) s")
            try await Task.sleep(nanoseconds: pause * 1_000_000_000)
        }
        withExtendedLifetime(document) {}
    }

    static func nodeCount(_ node: KDBXNode) -> Int {
        node.children.reduce(1) { $0 + nodeCount($1) }
    }

    static func mallocInUse() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Int(stats.size_in_use)
    }

    static func physFootprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint) : 0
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

    /// The reader keeps a compacted copy of the parsed tree; it must be equal,
    /// and share protected values rather than copy them.
    @Test func compactedTreeIsEqualAndSharesSecrets() {
        let root = KDBXNode(name: "KeePassFile", children: [Self.tree()])
        let compacted = root.compacted()
        #expect(compacted == root)
        func firstSecret(_ node: KDBXNode) -> SecureBytes? {
            if case .protected(let secret) = node.content { return secret }
            return node.children.lazy.compactMap(firstSecret).first
        }
        #expect(firstSecret(compacted) === firstSecret(root))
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
