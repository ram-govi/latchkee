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

    @Test func innerHeaderHoldsStreamKeyInSecureBytes() throws {
        let key = (0..<64).map { UInt8($0) }
        let payload: [UInt8] = [1] + Int32(4).littleEndianBytes + UInt32(3).littleEndianBytes
            + [2] + Int32(64).littleEndianBytes + key + [0] + Int32(0).littleEndianBytes
        let inner = try InnerHeader(parsing: payload)
        #expect(inner.streamKey.unsafeCopy() == key)
        #expect(inner.serialize() == payload)
    }
}
