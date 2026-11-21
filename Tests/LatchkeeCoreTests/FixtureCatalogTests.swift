import Foundation
@testable import LatchkeeCore
import Testing

/// Every fixture gives its expected result, and every one that opens survives
/// an unchanged save (design item 55, Goals 8 and 9).
@Suite("Fixture catalog")
struct FixtureCatalogTests {
    @Test(.enabled(if: !FixtureCatalog.present.isEmpty), arguments: FixtureCatalog.present)
    func givesExpectedResult(_ fixture: FixtureCatalog.Fixture) async throws {
        switch fixture.expected {
        case .opens:
            let document = try await FixtureCatalog.document(fixture)
            #expect(document.root.name == "KeePassFile")
        case .fails(let expected):
            await #expect(throws: expected) { try await fixture.open() }
        }
    }

    @Test(.enabled(if: !FixtureCatalog.presentOpening.isEmpty), arguments: FixtureCatalog.presentOpening)
    func unchangedSaveRoundTrips(_ fixture: FixtureCatalog.Fixture) async throws {
        let original = try await FixtureCatalog.document(fixture)
        let key = try fixture.key()
        let data = try await KDBX4Writer.serialize(original, key: key,
                                                   settings: .init(kdf: KDBX4WriterTests.fastArgon2))
        let reopened = try await KDBX4Reader.open(data: data, key: key)
        #expect(Self.resolvingAttachments(reopened) == Self.resolvingAttachments(original))
        #expect(reopened.header.cipher == original.header.cipher)
        #expect(reopened.header.compression == original.header.compression)
        #expect(reopened.header.versionMinor == original.header.versionMinor)
    }

    @Test func catalogNamesAreUnique() {
        #expect(Set(FixtureCatalog.all.map(\.name)).count == FixtureCatalog.all.count)
    }

    /// The tree with every `<Binary><Value Ref="n"/>` replaced by the bytes it
    /// resolves to, so two documents compare equal when their pools are numbered
    /// differently but every reference reaches the same bytes (Goal 8).
    static func resolvingAttachments(_ document: KDBX4Document) -> KDBXNode {
        resolve(document.root, pool: document.innerHeader.binaries, inBinary: false)
    }

    private static func resolve(_ node: KDBXNode, pool: [InnerHeader.Binary], inBinary: Bool) -> KDBXNode {
        var node = node
        if inBinary, node.name == "Value", let ref = node.attribute("Ref") {
            node.attributes.removeAll { $0.name == "Ref" }
            let resolved = Int(ref).flatMap { pool.indices.contains($0) ? pool[$0] : nil }
            node.attributes.append(.init(name: "ResolvedBytes",
                                         value: resolved.map { $0.withUnsafeBytes { Data($0) }.base64EncodedString() } ?? "missing"))
            return node
        }
        node.children = node.children.map { resolve($0, pool: pool, inBinary: node.name == "Binary") }
        return node
    }
}
