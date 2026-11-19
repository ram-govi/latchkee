import Testing
@testable import LatchkeeCore

@Suite("Zlib codec")
struct ZlibCodecTests {
    /// `gzip.compress(b'Hello, KDBX 4!\n' * 3, mtime=0)` from Python 3.
    static let pythonGzip = hex("1f8b08000000000002fff348cdc9c9d751f076718a503051e4f2c0cb050022c062262d000000")
    static let pythonPlain = Array(String(repeating: "Hello, KDBX 4!\n", count: 3).utf8)

    @Test func inflatesPythonGzip() throws {
        #expect(try ZlibCodec.inflate(Self.pythonGzip) == Self.pythonPlain)
    }

    @Test(arguments: [0, 1, 100, 70_000, 300_000])
    func roundTrips(size: Int) throws {
        let data = (0..<size).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) }
        let packed = ZlibCodec.deflate(data)
        #expect(Array(packed.prefix(3)) == [0x1F, 0x8B, 0x08])
        #expect(try ZlibCodec.inflate(packed) == data)
    }

    @Test func noneCompressionReturnsInputUnchanged() throws {
        let data: [UInt8] = [1, 2, 3]
        #expect(try ZlibCodec.decompressPayload(data, compression: .none) == data)
    }

    @Test func gzipCompressionInflates() throws {
        #expect(try ZlibCodec.decompressPayload(Self.pythonGzip, compression: .gzip) == Self.pythonPlain)
    }

    // MARK: Errors

    @Test func badCRCIsReported() {
        var bad = Self.pythonGzip
        bad[bad.count - 8] ^= 0x01  // first byte of the CRC-32 trailer
        #expect(throws: KDBXError.gzipCRCMismatch) { try ZlibCodec.inflate(bad) }
    }

    @Test func badLengthTrailerIsReported() {
        var bad = Self.pythonGzip
        bad[bad.count - 4] ^= 0x01  // first byte of the ISIZE trailer
        #expect(throws: KDBXError.gzipCRCMismatch) { try ZlibCodec.inflate(bad) }
    }

    @Test func truncationIsReported() {
        for length in 1..<Self.pythonGzip.count {
            #expect(throws: KDBXError.self) { try ZlibCodec.inflate(Array(Self.pythonGzip.prefix(length))) }
        }
    }

    @Test func emptyInputIsRejected() {
        #expect(throws: KDBXError.corruptPayload("gzip stream is empty")) { try ZlibCodec.inflate([]) }
    }

    @Test func nonGzipInputIsRejected() {
        #expect(throws: KDBXError.self) { try ZlibCodec.inflate(Array("plain text, not gzip".utf8)) }
    }

    /// KeePass writes one gzip member; anything after it is rejected.
    @Test func trailingDataIsRejected() {
        let twoMembers = hex("1f8b08000000000002ffcbcf4b0500f1866c7a030000001f8b08000000000002ff2b29cf0700668aca1103000000")
        #expect(throws: KDBXError.corruptPayload("23 unexpected bytes after the gzip stream")) {
            try ZlibCodec.inflate(twoMembers)
        }
    }

    @Test func outputLimitStopsDecompressionBombs() {
        let zeros = ZlibCodec.deflate([UInt8](repeating: 0, count: 3 * 1024 * 1024))
        #expect(zeros.count < 10_000)
        #expect(throws: KDBXError.corruptPayload("decompressed data exceeds 2 MB")) {
            try ZlibCodec.inflate(zeros, maxOutput: 2 * 1024 * 1024)
        }
    }

    // MARK: Real KeePassXC file

    /// The decompressed payload starts with the KDBX 4 inner header: field 0x01
    /// (inner stream cipher, 4 bytes) then field 0x02 (64-byte inner stream key).
    @Test func realFixtureDecompressesToInnerHeader() throws {
        let header = RealFixture.header
        let keys = RealFixture.correctKeys
        let ciphertext = try KDBX4BlockStream.read(RealFixture.bytes, from: header.payloadOffset, keys: keys)
        let compressed = try CipherEngine.decrypt(ciphertext, cipher: header.cipher, key: keys.encryptionKey, iv: header.encryptionIV)
        let payload = try ZlibCodec.decompressPayload(compressed, compression: header.compression)

        #expect(payload[0] == 0x01)
        #expect(Array(payload[1..<5]) == UInt32(4).littleEndianBytes)
        #expect(Array(payload[5..<9]) == UInt32(3).littleEndianBytes, "inner stream cipher 3 = ChaCha20")
        #expect(payload[9] == 0x02)
        #expect(Array(payload[10..<14]) == UInt32(64).littleEndianBytes)
        let xmlStart = try #require(payload.firstRange(of: Array("<?xml".utf8)))
        #expect(xmlStart.lowerBound > 14 + 64)
    }
}
