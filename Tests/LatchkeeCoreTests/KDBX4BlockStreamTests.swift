import CryptoKit
import Foundation
import Testing
@testable import LatchkeeCore

/// Keys and header for the real KeePassXC fixture (password "test"), derived once.
/// Derivation runs the database's own Argon2d settings (64 MiB, 80 iterations).
enum RealFixture {
    static let bytes: [UInt8] = {
        let url = Bundle.module.url(forResource: "Fixtures/kxc-argon2d-aes.kdbx", withExtension: nil)!
        return [UInt8](try! Data(contentsOf: url))
    }()

    static let header = try! KDBX4Header(parsing: bytes)

    static func keys(password: String) -> PayloadKeys {
        // Password-only composite key: SHA-256(SHA-256(password)).
        let composite = Array(SHA256.hash(data: Array(SHA256.hash(data: Array(password.utf8)))))
        guard case let .argon2(variant, version, salt, iterations, memory, parallelism) = header.kdf else {
            fatalError("fixture is Argon2")
        }
        let transformed = try! Argon2Raw.hash(
            variant: variant, version: version, password: composite, salt: salt,
            iterations: UInt32(iterations), memoryKiB: UInt32(memory / 1024),
            parallelism: parallelism, length: 32)
        return PayloadKeys(masterSeed: header.masterSeed, transformedKey: transformed)
    }

    static let correctKeys = keys(password: "test")
}

@Suite("KDBX4 block stream")
struct KDBX4BlockStreamTests {
    static let keys = PayloadKeys(
        masterSeed: [UInt8](repeating: 0x5E, count: 32),
        transformedKey: [UInt8](repeating: 0x7A, count: 32))

    static func payload(_ count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
    }

    // MARK: Real KeePassXC file

    @Test func realFixtureHeaderHMACVerifiesWithCorrectPassword() throws {
        try RealFixture.header.verifyHMAC(with: RealFixture.correctKeys)
    }

    @Test func realFixtureRejectsWrongPassword() {
        #expect(throws: KDBXError.wrongCredentials) {
            try RealFixture.header.verifyHMAC(with: RealFixture.keys(password: "wrong"))
        }
    }

    @Test func realFixtureBlocksVerify() throws {
        let ciphertext = try KDBX4BlockStream.read(
            RealFixture.bytes, from: RealFixture.header.payloadOffset, keys: RealFixture.correctKeys)
        #expect(!ciphertext.isEmpty)
        #expect(ciphertext.count % 16 == 0, "AES-CBC ciphertext is a whole number of blocks")
    }

    @Test func realFixtureTamperedPayloadIsRejected() {
        var bytes = RealFixture.bytes
        bytes[RealFixture.header.payloadOffset + 40] ^= 0x01
        #expect(throws: KDBXError.blockHMACMismatch(index: 0)) {
            try KDBX4BlockStream.read(bytes, from: RealFixture.header.payloadOffset, keys: RealFixture.correctKeys)
        }
    }

    // MARK: Round trip

    @Test(arguments: [0, 1, 15, 16, 17, 48, 100])
    func roundTrips(size: Int) throws {
        let data = Self.payload(size)
        let framed = KDBX4BlockStream.write(data, keys: Self.keys, blockSize: 16)
        #expect(try KDBX4BlockStream.read(framed, from: 0, keys: Self.keys) == data)
    }

    @Test func defaultBlockSizeRoundTrips() throws {
        let data = Self.payload(KDBX4BlockStream.defaultBlockSize + 5)
        let framed = KDBX4BlockStream.write(data, keys: Self.keys)
        #expect(try KDBX4BlockStream.read(framed, from: 0, keys: Self.keys) == data)
    }

    @Test func readsFromOffset() throws {
        let data = Self.payload(40)
        let framed = [9, 9, 9] + KDBX4BlockStream.write(data, keys: Self.keys, blockSize: 16)
        #expect(try KDBX4BlockStream.read(framed, from: 3, keys: Self.keys) == data)
    }

    // MARK: Tampering

    @Test func wrongKeysFailOnFirstBlock() {
        let framed = KDBX4BlockStream.write(Self.payload(40), keys: Self.keys, blockSize: 16)
        let other = PayloadKeys(masterSeed: [UInt8](repeating: 1, count: 32), transformedKey: [UInt8](repeating: 2, count: 32))
        #expect(throws: KDBXError.blockHMACMismatch(index: 0)) {
            try KDBX4BlockStream.read(framed, from: 0, keys: other)
        }
    }

    @Test func flippedDataByteNamesTheBlock() {
        var framed = KDBX4BlockStream.write(Self.payload(40), keys: Self.keys, blockSize: 16)
        framed[(36 + 16) + 36 + 3] ^= 0x80  // inside block 1's data
        #expect(throws: KDBXError.blockHMACMismatch(index: 1)) {
            try KDBX4BlockStream.read(framed, from: 0, keys: Self.keys)
        }
    }

    @Test func swappedBlocksAreRejected() {
        let framed = KDBX4BlockStream.write(Self.payload(32), keys: Self.keys, blockSize: 16)
        let block = 36 + 16
        let swapped = Array(framed[block..<2 * block]) + Array(framed[0..<block]) + Array(framed[(2 * block)...])
        #expect(throws: KDBXError.blockHMACMismatch(index: 0)) {
            try KDBX4BlockStream.read(swapped, from: 0, keys: Self.keys)
        }
    }

    @Test func missingTerminatorIsRejected() {
        let framed = KDBX4BlockStream.write(Self.payload(32), keys: Self.keys, blockSize: 16)
        #expect(throws: KDBXError.corruptPayload("block 2 is truncated")) {
            try KDBX4BlockStream.read(Array(framed.dropLast(36)), from: 0, keys: Self.keys)
        }
    }

    @Test func trailingBytesAreRejected() {
        let framed = KDBX4BlockStream.write(Self.payload(20), keys: Self.keys, blockSize: 16) + [0]
        #expect(throws: KDBXError.corruptPayload("1 unexpected bytes after the last block")) {
            try KDBX4BlockStream.read(framed, from: 0, keys: Self.keys)
        }
    }

    @Test func negativeLengthIsRejected() {
        let framed = [UInt8](repeating: 0, count: 32) + Int32(-1).littleEndianBytes
        #expect(throws: KDBXError.corruptPayload("block 0 has negative length")) {
            try KDBX4BlockStream.read(framed, from: 0, keys: Self.keys)
        }
    }

    /// Every truncation must throw a KDBXError rather than crash or return data.
    @Test func everyTruncationThrows() {
        let framed = KDBX4BlockStream.write(Self.payload(50), keys: Self.keys, blockSize: 16)
        for length in 0..<framed.count {
            #expect(throws: KDBXError.self) {
                try KDBX4BlockStream.read(Array(framed.prefix(length)), from: 0, keys: Self.keys)
            }
        }
    }

    /// Every single-byte change must be detected.
    @Test func everyByteFlipThrows() {
        let framed = KDBX4BlockStream.write(Self.payload(50), keys: Self.keys, blockSize: 16)
        for index in framed.indices {
            var copy = framed
            copy[index] ^= 0x01
            #expect(throws: KDBXError.self) { try KDBX4BlockStream.read(copy, from: 0, keys: Self.keys) }
        }
    }
}
