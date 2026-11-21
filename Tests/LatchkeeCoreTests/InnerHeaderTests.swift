import Testing
@testable import LatchkeeCore

extension RealFixture {
    /// Decompressed payload of the real KeePassXC file: inner header + XML.
    static let payload: [UInt8] = {
        let keys = correctKeys
        let ciphertext = try! KDBX4BlockStream.read(bytes, from: header.payloadOffset, keys: keys)
        let compressed = try! CipherEngine.decrypt(ciphertext, cipher: header.cipher, key: keys.encryptionKey, iv: header.encryptionIV)
        return try! ZlibCodec.decompressPayload(compressed, compression: header.compression)
    }()
}

@Suite("Inner header")
struct InnerHeaderTests {
    static func field(_ id: UInt8, _ value: [UInt8]) -> [UInt8] {
        [id] + Int32(value.count).littleEndianBytes + value
    }

    static let key64 = [UInt8](repeating: 0xA5, count: 64)
    static let xml = Array("<?xml version=\"1.0\"?><KeePassFile/>".utf8)

    static func payload(_ fields: [UInt8]...) -> [UInt8] {
        fields.flatMap { $0 } + field(0, []) + xml
    }

    // MARK: Real KeePassXC file

    @Test func realFixtureInnerHeader() throws {
        let inner = try InnerHeader(parsing: RealFixture.payload)
        #expect(inner.streamCipher == .chaCha20)
        #expect(inner.streamKey.count == 64)
        #expect(inner.binaries.isEmpty, "fixture has no attachments")
        #expect(inner.unknownFields.isEmpty)
        #expect(Array(RealFixture.payload[inner.xmlOffset...].prefix(5)) == Array("<?xml".utf8))
    }

    /// Writing the parsed header back reproduces the file's bytes exactly.
    @Test func realFixtureInnerHeaderRoundTrips() throws {
        let inner = try InnerHeader(parsing: RealFixture.payload)
        #expect(inner.serialize() == Array(RealFixture.payload[0..<inner.xmlOffset]))
    }

    // MARK: Synthetic

    @Test func parsesBinariesInOrderWithFlags() throws {
        let payload = Self.payload(
            Self.field(1, UInt32(3).littleEndianBytes),
            Self.field(2, Self.key64),
            Self.field(3, [0x01] + Array("secret".utf8)),
            Self.field(3, [0x00]),
            Self.field(3, [0x00, 9, 8, 7]))
        let inner = try InnerHeader(parsing: payload)
        #expect(inner.binaries == [
            .init(flags: 1, bytes: Array("secret".utf8)),
            .init(flags: 0, bytes: []),
            .init(flags: 0, bytes: [9, 8, 7]),
        ])
        #expect(inner.binaries[0].isProtected && !inner.binaries[1].isProtected)
        #expect(Array(payload[inner.xmlOffset...]) == Self.xml)
        #expect(inner.serialize() + Self.xml == payload)
    }

    @Test func acceptsSalsa20() throws {
        let inner = try InnerHeader(parsing: Self.payload(
            Self.field(1, UInt32(2).littleEndianBytes), Self.field(2, [UInt8](repeating: 1, count: 32))))
        #expect(inner.streamCipher == .salsa20)
    }

    @Test func keepsUnknownFields() throws {
        let inner = try InnerHeader(parsing: Self.payload(
            Self.field(1, UInt32(3).littleEndianBytes), Self.field(2, Self.key64), Self.field(0x42, [1, 2, 3])))
        #expect(inner.unknownFields == [.init(id: 0x42, value: [1, 2, 3])])
    }

    @Test(arguments: [UInt32(0), 1, 4])
    func rejectsUnsupportedStreamCipher(id: UInt32) {
        #expect(throws: KDBXError.corruptPayload("inner header: unsupported stream cipher \(id)")) {
            try InnerHeader(parsing: Self.payload(Self.field(1, id.littleEndianBytes), Self.field(2, Self.key64)))
        }
    }

    @Test func rejectsMissingFields() {
        #expect(throws: KDBXError.corruptPayload("inner header: missing stream cipher")) {
            try InnerHeader(parsing: Self.payload(Self.field(2, Self.key64)))
        }
        #expect(throws: KDBXError.corruptPayload("inner header: missing stream key")) {
            try InnerHeader(parsing: Self.payload(Self.field(1, UInt32(3).littleEndianBytes)))
        }
    }

    @Test func rejectsDuplicatesAndBadValues() {
        let id = Self.field(1, UInt32(3).littleEndianBytes)
        let key = Self.field(2, Self.key64)
        #expect(throws: KDBXError.corruptPayload("inner header: duplicate stream cipher")) {
            try InnerHeader(parsing: Self.payload(id, id, key))
        }
        #expect(throws: KDBXError.corruptPayload("inner header: duplicate stream key")) {
            try InnerHeader(parsing: Self.payload(id, key, key))
        }
        #expect(throws: KDBXError.corruptPayload("inner header: empty stream key")) {
            try InnerHeader(parsing: Self.payload(id, Self.field(2, [])))
        }
        #expect(throws: KDBXError.corruptPayload("inner header: stream cipher id length 2")) {
            try InnerHeader(parsing: Self.payload(Self.field(1, [3, 0]), key))
        }
        #expect(throws: KDBXError.corruptPayload("inner header: binary without flags")) {
            try InnerHeader(parsing: Self.payload(id, key, Self.field(3, [])))
        }
        #expect(throws: KDBXError.corruptPayload("inner header: field 3 has negative length")) {
            try InnerHeader(parsing: id + key + [3] + Int32(-5).littleEndianBytes)
        }
    }

    /// Every truncation of the real inner header throws a payload error.
    @Test func everyTruncationThrows() throws {
        let inner = try InnerHeader(parsing: RealFixture.payload)
        for length in 0..<inner.xmlOffset {
            #expect(throws: KDBXError.self) { try InnerHeader(parsing: Array(RealFixture.payload.prefix(length))) }
        }
    }
}
