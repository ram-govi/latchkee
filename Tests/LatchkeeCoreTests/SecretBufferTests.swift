import Foundation
@testable import LatchkeeCore
import Testing

@Suite("Secret buffers (Phase 4)")
struct SecretBufferTests {
    private struct FillFailed: Error {}

    @Test func fillWritesTheBufferOnce() {
        var calls = 0
        let bytes = SecureBytes(count: 4) { (buffer: UnsafeMutableRawBufferPointer) in
            calls += 1
            for i in buffer.indices { buffer[i] = UInt8(i + 1) }
        }
        #expect(calls == 1)
        #expect(bytes.unsafeCopy() == [1, 2, 3, 4])
    }

    @Test func fillErrorPropagates() {
        #expect(throws: FillFailed.self) {
            _ = try SecureBytes(count: 8) { (_: UnsafeMutableRawBufferPointer) throws(FillFailed) in
                throw FillFailed()
            }
        }
    }

    @Test func secureRandomBytesAreFreshEachTime() throws {
        let a = try KDBX4Writer.secureRandomBytes(64)
        let b = try KDBX4Writer.secureRandomBytes(64)
        #expect(a.count == 64)
        #expect(a != b)
    }

    @Test func readSecureCopiesAndAdvances() throws {
        var reader = ByteReader([9, 1, 2, 3, 8])
        _ = try reader.readUInt8("lead")
        let secret = try reader.readSecure(3, "secret")
        #expect(secret.unsafeCopy() == [1, 2, 3])
        #expect(reader.offset == 4)
        #expect(try reader.readUInt8("tail") == 8)
    }

    @Test func readSecurePastEndThrows() {
        var reader = ByteReader([1, 2])
        #expect(throws: KDBXError.self) { try reader.readSecure(3, "secret") }
        #expect(throws: KDBXError.self) { try reader.readSecure(-1, "secret") }
    }

    @Test func wipedChaCha20CannotProduceKeystream() throws {
        var stream = ChaCha20(key: [UInt8](repeating: 1, count: 32), nonce: [UInt8](repeating: 2, count: 12))
        var bytes: [UInt8] = [0, 0, 0]
        try stream.apply(&bytes)
        stream.wipe()
        #expect(throws: KDBXError.self) {
            var more = [UInt8](repeating: 0, count: 70)
            try stream.apply(&more)
        }
    }

    static func headerWithBinaries(_ items: [(UInt8, [UInt8])]) -> [UInt8] {
        var out: [UInt8] = [1] + Int32(4).littleEndianBytes + UInt32(3).littleEndianBytes
            + [2] + Int32(64).littleEndianBytes + [UInt8](repeating: 7, count: 64)
        for (flags, bytes) in items { out += [3] + Int32(bytes.count + 1).littleEndianBytes + [flags] + bytes }
        return out + [0] + Int32(0).littleEndianBytes
    }

    @Test func flaggedAttachmentParsesAsProtectedAndRoundTrips() throws {
        let payload = Self.headerWithBinaries([(1, Array("secret".utf8)), (0, [9, 8]), (1, [])])
        let inner = try InnerHeader(parsing: payload)
        guard case .protected(let secret) = inner.binaries[0].content else {
            Issue.record("flagged item is not protected")
            return
        }
        #expect(secret.unsafeCopy() == Array("secret".utf8))
        #expect(inner.binaries[1].content == .plain([9, 8]))
        #expect(inner.binaries[2].size == 0)
        #expect(inner.serialize() == payload)
    }

    /// Lock releases the document; the last release wipes and frees the item.
    @Test func protectedAttachmentIsReleasedWithTheLastDocument() throws {
        weak var weakSecret: SecureBytes?
        do {
            let inner = try InnerHeader(parsing: Self.headerWithBinaries([(1, Array("secret".utf8))]))
            var document = KDBX4Document(header: try KDBX4Header(parsing: RealFixture.bytes), innerHeader: inner,
                                         root: KDBXNode(name: "KeePassFile"))
            if case .protected(let secret) = document.innerHeader.binaries[0].content { weakSecret = secret }
            #expect(weakSecret != nil)
            document.root = KDBXNode(name: "KeePassFile")
        }
        #expect(weakSecret == nil)
    }

    @Test func addProtectedBinaryAlwaysAppends() throws {
        var inner = try InnerHeader(parsing: Self.headerWithBinaries([(0, Array("same".utf8))]))
        let index = inner.addProtectedBinary(SecureBytes(copying: Array("same".utf8)))
        #expect(index == 1)
        #expect(inner.binaries.count == 2)
        #expect(inner.binaries[1].isProtected)
    }

    @Test func innerHeaderHoldsStreamKeyInSecureBytes() throws {
        let key = (0..<64).map { UInt8($0) }
        let payload: [UInt8] = [1] + Int32(4).littleEndianBytes + UInt32(3).littleEndianBytes
            + [2] + Int32(64).littleEndianBytes + key + [0] + Int32(0).littleEndianBytes
        let inner = try InnerHeader(parsing: payload)
        #expect(inner.streamKey.unsafeCopy() == key)
        #expect(inner.serialize() == payload)
    }
}
