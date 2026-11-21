import Foundation
@testable import LatchkeeCore
import Testing

@Suite("Packed History")
struct PackedNodesTests {
    static func history(_ versions: Int) -> KDBXNode {
        KDBXNode(name: "History", children: (0..<versions).map { i in
            KDBXNode(name: "Entry", children: [
                KDBXNode(name: "UUID", content: .text("AAAAAAAAAAAAAAAAAAAAAA==")),
                KDBXNode(name: "String", children: [
                    KDBXNode(name: "Key", content: .text("Password")),
                    KDBXNode(name: "Value", attributes: [.init(name: "Protected", value: "True")],
                             content: .protected(SecureBytes(copying: Array("secret \(i)".utf8)))),
                ]),
                KDBXNode(name: "String", children: [
                    KDBXNode(name: "Key", content: .text("Notes")),
                    KDBXNode(name: "Value", content: .text(String(repeating: "é ", count: 100 + i))),
                ]),
                KDBXNode(name: "Binary", children: [
                    KDBXNode(name: "Key", content: .text("a.txt")),
                    KDBXNode(name: "Value", attributes: [.init(name: "Ref", value: "\(i)")]),
                ]),
            ])
        })
    }

    @Test func randomTreesSurvivePacking() {
        for seed in UInt64(0)..<300 {
            var rng = SeededGenerator(seed: seed)
            var budget = 100
            let nodes = (0..<Int.random(in: 0...4, using: &rng)).map { _ in
                RandomTree.node(depth: 1, budget: &budget, using: &rng)
            }
            #expect(PackedNodes(nodes).unpack() == nodes, "seed \(seed)")
        }
    }

    @Test func compactingPacksHistoryOnly() {
        let entry = KDBXNode(name: "Entry", children: [KDBXNode(name: "UUID", content: .text("x")), Self.history(3)])
        let root = KDBXNode(name: "KeePassFile", children: [entry])
        let compacted = root.compacted()
        #expect(compacted == root)
        #expect(!compacted.hasPackedChildren)
        let history = compacted.children[0].children[1]
        #expect(history.hasPackedChildren)
        #expect(history.children.count == 3)
        #expect(compacted.compacted() == compacted)
    }

    @Test func packedAndTreeFormsCompareEqual() {
        let tree = Self.history(2)
        let packed = KDBXNode(name: "KeePassFile", children: [tree]).compacted().children[0]
        #expect(packed.hasPackedChildren)
        #expect(packed == tree)
        #expect(tree == packed)
        var changed = tree
        changed.children[1].children[0].content = .text("BBBBBBBBBBBBBBBBBBBBBB==")
        #expect(packed != changed)
    }

    @Test func changingPackedChildrenStoresATree() {
        var history = KDBXNode(name: "R", children: [Self.history(2)]).compacted().children[0]
        history.children.append(KDBXNode(name: "Entry"))
        #expect(!history.hasPackedChildren)
        #expect(history.children.count == 3)
        #expect(history.children[0] == Self.history(2).children[0])
    }

    @Test func emptyHistoryIsNotPacked() {
        let compacted = KDBXNode(name: "R", children: [KDBXNode(name: "History")]).compacted()
        #expect(!compacted.children[0].hasPackedChildren)
    }

    /// A saved History is packed again when the file is reopened, and its
    /// protected values come back intact.
    @Test func historySurvivesSaveAndReopen() async throws {
        var document = try await KDBX4WriterTests.fixture.value
        let groupPath = try #require(document.root.children.firstIndex { $0.name == "Root" })
        var root = document.root.children[groupPath]
        let groupIndex = try #require(root.children.firstIndex { $0.name == "Group" })
        let entryIndex = try #require(root.children[groupIndex].children.firstIndex { $0.name == "Entry" })
        // The fixture's entry already has an empty <History/>; fill that one.
        var entry = root.children[groupIndex].children[entryIndex]
        entry.children.removeAll { $0.name == "History" }
        entry.children.append(Self.history(2))
        root.children[groupIndex].children[entryIndex] = entry
        document.root.children[groupPath] = root

        let key = try CompositeKey(password: "test")
        let data = try await KDBX4Writer.serialize(document, key: key, settings: .init(kdf: KDBX4WriterTests.fastArgon2))
        let reopened = try await KDBX4Reader.open(data: data, key: key)
        // The History's <Binary> references point into an empty pool, so the
        // save drops them (Decision 13); everything else comes back unchanged.
        let expected = AttachmentCompactor.compact(root: document.root, binaries: document.innerHeader.binaries).0
        #expect(reopened.root == expected)
        let history = try #require(reopened.root.node(at: ["Root", "Group", "Entry", "History"]))
        #expect(history.hasPackedChildren)
        try #require(history.children.count == 2)
        let secret = history.children[1].children[1].child(named: "Value")
        if case .protected(let bytes)? = secret?.content {
            #expect(bytes.unsafeCopy() == Array("secret 1".utf8))
        } else {
            Issue.record("protected value lost")
        }
    }
}
