import Foundation
@testable import LatchkeeCore
import Testing

/// Decision 13, design item 62.
@Suite("Attachment compactor")
struct AttachmentCompactorTests {
    typealias Binary = InnerHeader.Binary

    static func binary(_ key: String, _ ref: String?) -> KDBXNode {
        KDBXNode(name: "Binary", children: [
            KDBXNode(name: "Key", content: .text(key)),
            KDBXNode(name: "Value", attributes: ref.map { [.init(name: "Ref", value: $0)] } ?? []),
        ])
    }

    static func entry(_ binaries: [KDBXNode], history: [[KDBXNode]] = []) -> KDBXNode {
        var children = [KDBXNode(name: "UUID", content: .text("x"))] + binaries
        if !history.isEmpty {
            children.append(KDBXNode(name: "History", children: history.map { KDBXNode(name: "Entry", children: $0) }))
        }
        return KDBXNode(name: "Entry", children: children)
    }

    static func file(_ entries: [KDBXNode]) -> KDBXNode {
        KDBXNode(name: "KeePassFile", children: [
            KDBXNode(name: "Root", children: [KDBXNode(name: "Group", children: entries)]),
        ]).compacted()  // History packed, as the reader leaves it
    }

    static func plain(_ text: String) -> Binary { Binary(flags: 0, bytes: Array(text.utf8)) }
    static func secret(_ text: String) -> Binary { Binary(flags: 1, bytes: Array(text.utf8)) }

    static func refs(_ root: KDBXNode) -> [String] {
        var out: [String] = []
        func walk(_ node: KDBXNode) {
            if node.name == "Binary", let key = node.child(named: "Key")?.text {
                out.append("\(key)=\(node.child(named: "Value")?.attribute("Ref") ?? "-")")
            }
            node.children.forEach(walk)
        }
        walk(root)
        return out
    }

    static func text(_ item: Binary) -> String {
        item.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }
    }

    @Test func equalBytesBecomeOneItem() {
        let root = Self.file([Self.entry([Self.binary("a", "0"), Self.binary("b", "1")])])
        let (out, pool) = AttachmentCompactor.compact(root: root, binaries: [Self.plain("same"), Self.plain("same")])
        #expect(pool.count == 1)
        #expect(Self.refs(out) == ["a=0", "b=0"])
    }

    @Test func itemReferencedOnlyFromHistorySurvives() {
        let root = Self.file([Self.entry([], history: [[Self.binary("old.key", "0")]])])
        let (out, pool) = AttachmentCompactor.compact(root: root, binaries: [Self.secret("k")])
        #expect(pool.count == 1)
        #expect(Self.refs(out) == ["old.key=0"])
    }

    @Test func unreferencedItemIsDropped() {
        let root = Self.file([Self.entry([Self.binary("b", "1")])])
        let (out, pool) = AttachmentCompactor.compact(root: root, binaries: [Self.plain("unused"), Self.plain("used")])
        #expect(pool.map(Self.text) == ["used"])
        #expect(Self.refs(out) == ["b=0"])
    }

    @Test func outOfRangeReferenceIsRemovedAndMissingRefKept() {
        let root = Self.file([Self.entry([Self.binary("broken", "9"), Self.binary("nan", "x"), Self.binary("inline", nil)])])
        let (out, pool) = AttachmentCompactor.compact(root: root, binaries: [Self.plain("p")])
        #expect(pool.isEmpty)
        #expect(Self.refs(out) == ["inline=-"])
    }

    @Test func mergedItemIsProtectedIfEitherSourceWas() {
        let root = Self.file([Self.entry([Self.binary("a", "0"), Self.binary("b", "1")])])
        let (_, pool) = AttachmentCompactor.compact(root: root, binaries: [Self.plain("same"), Self.secret("same")])
        #expect(pool.count == 1)
        #expect(pool[0].isProtected)
        if case .protected = pool[0].content {} else { Issue.record("merged item is not held in SecureBytes") }
    }

    @Test func newIndexesFollowFirstUseEntryThenHistory() {
        let root = Self.file([
            Self.entry([Self.binary("e1", "2")], history: [[Self.binary("h1", "0")]]),
            Self.entry([Self.binary("e2", "1")]),
        ])
        let (out, pool) = AttachmentCompactor.compact(root: root,
                                                      binaries: [Self.plain("zero"), Self.plain("one"), Self.plain("two")])
        #expect(pool.map(Self.text) == ["two", "zero", "one"])
        #expect(Self.refs(out) == ["e1=0", "h1=1", "e2=2"])
    }

    @Test func compactingTwiceChangesNothing() {
        let root = Self.file([
            Self.entry([Self.binary("a", "3"), Self.binary("b", "0")], history: [[Self.binary("c", "1"), Self.binary("d", "7")]]),
        ])
        let first = AttachmentCompactor.compact(root: root,
                                                binaries: [Self.plain("x"), Self.secret("y"), Self.plain("unused"), Self.plain("x")])
        let second = AttachmentCompactor.compact(root: first.0, binaries: first.1)
        #expect(second.0 == first.0)
        #expect(second.1 == first.1)
    }
}
