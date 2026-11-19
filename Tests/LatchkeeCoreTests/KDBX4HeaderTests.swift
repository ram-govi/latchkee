import CryptoKit
import Foundation
import Testing
@testable import LatchkeeCore

/// Builds synthetic KDBX 4 headers so each rule can be tested in isolation.
struct HeaderBuilder {
    var signature2: UInt32 = 0xB54B_FB67
    var major: UInt16 = 4
    var minor: UInt16 = 1
    var cipher: UUID? = PayloadCipher.aesUUID
    var compression: [UInt8]? = UInt32(1).littleEndianBytes
    var seed: [UInt8]? = [UInt8](repeating: 0xAA, count: 32)
    var iv: [UInt8]? = [UInt8](repeating: 0xBB, count: 16)
    var kdf: VariantDictionary? = HeaderBuilder.argon2(version: 0x13)
    var extraFields: [(UInt8, [UInt8])] = []
    var corruptHash = false

    static func argon2(uuid: UUID = KDFParameters.argon2idUUID, version: UInt32) -> VariantDictionary {
        VariantDictionary(entries: [
            .init(key: "$UUID", value: .bytes(uuid.bytes)),
            .init(key: "S", value: .bytes([UInt8](repeating: 0x11, count: 32))),
            .init(key: "P", value: .uint32(2)),
            .init(key: "M", value: .uint64(64 * 1024 * 1024)),
            .init(key: "I", value: .uint64(10)),
            .init(key: "V", value: .uint32(version)),
        ])
    }

    func build() -> [UInt8] {
        var out = UInt32(0x9AA2_D903).littleEndianBytes + signature2.littleEndianBytes
        out += minor.littleEndianBytes + major.littleEndianBytes
        func field(_ id: UInt8, _ value: [UInt8]) {
            out += [id] + UInt32(value.count).littleEndianBytes + value
        }
        if let cipher { field(2, cipher.bytes) }
        if let compression { field(3, compression) }
        if let seed { field(4, seed) }
        if let iv { field(7, iv) }
        if let kdf { field(11, kdf.serialize()) }
        for (id, value) in extraFields { field(id, value) }
        field(0, [0x0D, 0x0A, 0x0D, 0x0A])
        var hash = Array(SHA256.hash(data: out))
        if corruptHash { hash[0] ^= 0xFF }
        return out + hash + [UInt8](repeating: 0xCC, count: 32) + [1, 2, 3]
    }
}

@Suite("KDBX4Header")
struct KDBX4HeaderTests {
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    @Test func parsesKeePassXCDefaultDatabase() throws {
        let data = try Self.fixture("kxc-argon2d-aes.kdbx")
        let header = try KDBX4Header(parsing: data)
        #expect(header.versionMajor == 4 && header.versionMinor == 0)
        #expect(header.cipher == .aes256CBC)
        #expect(header.compression == .gzip)
        #expect(header.masterSeed.count == 32)
        #expect(header.encryptionIV.count == 16)
        guard case let .argon2(variant, version, salt, iterations, memory, parallelism) = header.kdf else {
            Issue.record("expected Argon2, got \(header.kdf)")
            return
        }
        #expect(variant == .d)
        #expect(version == .v13)
        #expect(salt.count == 32)
        #expect(iterations == 80)
        #expect(memory == 64 * 1024 * 1024)
        #expect(parallelism == 4)
        #expect(header.publicCustomData != nil)
        #expect(header.headerHMAC.count == 32)
        #expect(header.payloadOffset == header.headerBytes.count + 64)
        #expect(header.payloadOffset < data.count)
    }

    @Test func kdfDictionaryRoundTripsExactly() throws {
        let data = [UInt8](try Self.fixture("kxc-argon2d-aes.kdbx"))
        let header = try KDBX4Header(parsing: data)
        let serialized = header.kdfDictionary.serialize()
        #expect(data.firstRange(of: serialized) != nil)
    }

    @Test func rejectsKDBX31WithMigrationMessage() throws {
        let error = #expect(throws: KDBXError.self) {
            try KDBX4Header(parsing: try Self.fixture("kdbx31-kxc-aeskdf.kdbx"))
        }
        #expect(error == .unsupportedVersion(major: 3, minor: 1))
        #expect(error?.userMessage.contains("convert it to KDBX 4") == true)
    }

    @Test func rejectsKeePass1File() {
        #expect(throws: KDBXError.legacyKDB) {
            try KDBX4Header(parsing: HeaderBuilder(signature2: 0xB54B_FB65).build())
        }
    }

    @Test func rejectsNonKeePassFile() {
        #expect(throws: KDBXError.notKeePassFile) { try KDBX4Header(parsing: Array("hello, world!".utf8)) }
        #expect(throws: KDBXError.notKeePassFile) { try KDBX4Header(parsing: []) }
    }

    @Test(arguments: [(UInt16(4), UInt16(2)), (5, 0), (2, 0)])
    func rejectsOtherVersions(major: UInt16, minor: UInt16) {
        #expect(throws: KDBXError.unsupportedVersion(major: major, minor: minor)) {
            try KDBX4Header(parsing: HeaderBuilder(major: major, minor: minor).build())
        }
    }

    @Test func rejectsTwofishWithSpecificMessage() {
        let error = #expect(throws: KDBXError.self) {
            try KDBX4Header(parsing: HeaderBuilder(cipher: KDBXError.twofishUUID).build())
        }
        #expect(error?.userMessage.contains("Twofish") == true)
    }

    @Test func acceptsChaCha20WithTwelveByteIV() throws {
        let header = try KDBX4Header(parsing: HeaderBuilder(
            cipher: PayloadCipher.chaCha20UUID, iv: [UInt8](repeating: 1, count: 12)).build())
        #expect(header.cipher == .chaCha20)
    }

    @Test func rejectsWrongIVLength() {
        #expect(throws: KDBXError.corruptHeader("IV length 16")) {
            try KDBX4Header(parsing: HeaderBuilder(cipher: PayloadCipher.chaCha20UUID).build())
        }
    }

    @Test func acceptsUncompressedPayload() throws {
        let header = try KDBX4Header(parsing: HeaderBuilder(compression: UInt32(0).littleEndianBytes).build())
        #expect(header.compression == PayloadCompression.none)
    }

    @Test func rejectsUnknownCompressionFlag() {
        #expect(throws: KDBXError.corruptHeader("compression flags")) {
            try KDBX4Header(parsing: HeaderBuilder(compression: UInt32(2).littleEndianBytes).build())
        }
    }

    @Test func rejectsHeaderWithBadHash() {
        #expect(throws: KDBXError.corruptHeader("SHA-256 mismatch")) {
            try KDBX4Header(parsing: HeaderBuilder(corruptHash: true).build())
        }
    }

    @Test func rejectsMissingRequiredField() {
        #expect(throws: KDBXError.corruptHeader("missing master seed")) {
            try KDBX4Header(parsing: HeaderBuilder(seed: nil).build())
        }
    }

    @Test func acceptsArgon2Version10() throws {
        let header = try KDBX4Header(parsing: HeaderBuilder(kdf: HeaderBuilder.argon2(version: 0x10)).build())
        guard case .argon2(_, let version, _, _, _, _) = header.kdf else { Issue.record("not Argon2"); return }
        #expect(version == .v10)
    }

    @Test func rejectsUnknownArgon2Version() {
        #expect(throws: KDBXError.unsupportedKDF(uuid: KDFParameters.argon2idUUID)) {
            try KDBX4Header(parsing: HeaderBuilder(kdf: HeaderBuilder.argon2(version: 0x12)).build())
        }
    }

    @Test(arguments: [KDFParameters.aesKDFUUID, KDFParameters.aesKDFLegacyUUID])
    func parsesAESKDF(uuid: UUID) throws {
        let dict = VariantDictionary(entries: [
            .init(key: "$UUID", value: .bytes(uuid.bytes)),
            .init(key: "R", value: .uint64(60_000)),
            .init(key: "S", value: .bytes([UInt8](repeating: 7, count: 32))),
        ])
        let header = try KDBX4Header(parsing: HeaderBuilder(kdf: dict).build())
        #expect(header.kdf == .aesKDF(seed: [UInt8](repeating: 7, count: 32), rounds: 60_000))
    }

    @Test func rejectsUnknownKDF() {
        let uuid = UUID()
        let dict = VariantDictionary(entries: [.init(key: "$UUID", value: .bytes(uuid.bytes))])
        #expect(throws: KDBXError.unsupportedKDF(uuid: uuid)) {
            try KDBX4Header(parsing: HeaderBuilder(kdf: dict).build())
        }
    }

    @Test func keepsUnknownFieldsInOrder() throws {
        let header = try KDBX4Header(parsing: HeaderBuilder(extraFields: [(42, [1, 2]), (9, [])]).build())
        #expect(header.unknownFields == [.init(id: 42, value: [1, 2]), .init(id: 9, value: [])])
    }

    /// Every truncation of a valid file must throw a KDBXError, never crash.
    @Test func everyTruncationThrows() throws {
        let data = [UInt8](try Self.fixture("kxc-argon2d-aes.kdbx"))
        let header = try KDBX4Header(parsing: data)
        for length in 0..<header.payloadOffset {
            #expect(throws: KDBXError.self) { try KDBX4Header(parsing: Array(data.prefix(length))) }
        }
    }

    /// Single-byte corruptions anywhere in the header must throw, never crash.
    @Test func everyByteFlipInHeaderThrows() throws {
        let data = [UInt8](try Self.fixture("kxc-argon2d-aes.kdbx"))
        let header = try KDBX4Header(parsing: data)
        for index in 0..<(header.headerBytes.count + 32) {
            var copy = data
            copy[index] ^= 0x5A
            #expect(throws: KDBXError.self) { try KDBX4Header(parsing: copy) }
        }
    }
}

@Suite("VariantDictionary")
struct VariantDictionaryTests {
    @Test func roundTripsAllTypes() throws {
        let dict = VariantDictionary(entries: [
            .init(key: "u32", value: .uint32(7)),
            .init(key: "u64", value: .uint64(.max)),
            .init(key: "b", value: .bool(true)),
            .init(key: "i32", value: .int32(-5)),
            .init(key: "i64", value: .int64(.min)),
            .init(key: "s", value: .string("héllo")),
            .init(key: "bytes", value: .bytes([0, 255])),
            .init(key: "future", value: .unknown(type: 0x77, raw: [9, 9])),
        ])
        let bytes = dict.serialize()
        let parsed = try VariantDictionary(parsing: bytes)
        #expect(parsed == dict)
        #expect(parsed.serialize() == bytes)
    }

    @Test func rejectsWrongMajorVersion() {
        #expect(throws: KDBXError.self) { try VariantDictionary(parsing: [0x00, 0x02, 0x00]) }
    }

    @Test func rejectsWrongFixedWidth() {
        let bad: [UInt8] = [0x00, 0x01, 0x04] + Int32(1).littleEndianBytes + [0x41] + Int32(3).littleEndianBytes + [1, 2, 3, 0]
        #expect(throws: KDBXError.self) { try VariantDictionary(parsing: bad) }
    }
}
