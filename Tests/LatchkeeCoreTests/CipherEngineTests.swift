import Testing
@testable import LatchkeeCore

/// Expected outputs come from RFC 7539 §2.4.2, NIST SP 800-38A F.2.5, and Python
/// `cryptography` 50.0 (OpenSSL) for the counter-0 ChaCha20 case.
@Suite("Cipher engine")
struct CipherEngineTests {
    static let sunscreen = Array("Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.".utf8)

    @Test func chaCha20RFC7539Vector() throws {
        var bytes = Self.sunscreen
        var stream = ChaCha20(key: Array(0..<32), nonce: hex("000000000000004a00000000"), counter: 1)
        try stream.apply(&bytes)
        #expect(bytes == hex("6e2e359a2568f98041ba0728dd0d6981e97e7aec1d4360c20a27afccfd9fae0bf91b65c5524733ab8f593dabcd62b3571639d624e65152ab8f530c359f0861d807ca0dbf500d6a6156a38e088a22b65e52bc514d16ccf806818ce91ab77937365af90bbf74a35be6b40b8eedf2785e42874d"))
    }

    static let pattern = (0..<200).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }
    static let counterZeroCiphertext = hex("e3222509c8b5f1549019d37f44b915d9d55d07ea322612fa10c2f8304ac1231543f5a8827c8178554764ef6547cab7eaa354e1b938d338cd1ac716660004d60123e1802aa8bcd9083ab57597df4d6400481fbca5957125a779f465265c22db59f52a87a18065e3c2744d5d1d418612f748b640db3eab34bc8105c79ae3a7f04293062dc2e1547eeda8e4385e8e04e5ef2322e88b1776cf173e5d151ac90640c15d61b3beab0aa3dfb82dafccf526194f8fd9555d6dcd78ba011abd65a83d740cad0fcea62d78c83e")

    @Test func chaCha20PayloadStartsAtCounterZero() throws {
        let out = try CipherEngine.encrypt(Self.pattern, cipher: .chaCha20,
                                           key: [UInt8](repeating: 0x42, count: 32), iv: [UInt8](repeating: 0x24, count: 12))
        #expect(out == Self.counterZeroCiphertext)
        let back = try CipherEngine.decrypt(out, cipher: .chaCha20,
                                            key: [UInt8](repeating: 0x42, count: 32), iv: [UInt8](repeating: 0x24, count: 12))
        #expect(back == Self.pattern)
    }

    /// The inner stream applies ChaCha20 to many small values in turn; the result
    /// must equal one pass over the concatenation.
    @Test(arguments: [[1, 63, 64, 72], [200], [0, 5, 0, 195], [64, 64, 64, 8]])
    func chaCha20KeepsPositionAcrossCalls(chunks: [Int]) throws {
        var stream = ChaCha20(key: [UInt8](repeating: 0x42, count: 32), nonce: [UInt8](repeating: 0x24, count: 12))
        var out: [UInt8] = []
        var start = 0
        for size in chunks {
            var piece = Array(Self.pattern[start..<start + size])
            try stream.apply(&piece)
            out += piece
            start += size
        }
        #expect(out == Self.counterZeroCiphertext)
    }

    static let nistKey = hex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
    static let nistIV = Array(UInt8(0)..<16)
    static let nistPlain = hex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51")
    static let nistCipherPadded = hex("f58c4c04d6e5f1ba779eabfb5f7bfbd69cfc4e967edb808d679f777bc6702c7d3a3aa5e0213db1a9901f9036cf5102d2")

    @Test func aesCBCNISTVectorWithPadding() throws {
        #expect(try CipherEngine.encrypt(Self.nistPlain, cipher: .aes256CBC, key: Self.nistKey, iv: Self.nistIV) == Self.nistCipherPadded)
        #expect(try CipherEngine.decrypt(Self.nistCipherPadded, cipher: .aes256CBC, key: Self.nistKey, iv: Self.nistIV) == Self.nistPlain)
    }

    @Test(arguments: [0, 1, 15, 16, 17, 1000])
    func aesCBCRoundTrips(size: Int) throws {
        let plain = Array(Self.pattern.prefix(size)) + [UInt8](repeating: 9, count: max(0, size - 200))
        let ct = try CipherEngine.encrypt(plain, cipher: .aes256CBC, key: Self.nistKey, iv: Self.nistIV)
        #expect(ct.count % 16 == 0 && ct.count > plain.count - 1)
        #expect(try CipherEngine.decrypt(ct, cipher: .aes256CBC, key: Self.nistKey, iv: Self.nistIV) == plain)
    }

    @Test func aesRejectsBadPadding() {
        var ct = Self.nistCipherPadded
        ct[ct.count - 17] ^= 0x01  // changes the last plaintext byte, i.e. the padding
        #expect(throws: KDBXError.corruptPayload("AES decryption failed (padding)")) {
            try CipherEngine.decrypt(ct, cipher: .aes256CBC, key: Self.nistKey, iv: Self.nistIV)
        }
    }

    @Test(arguments: [0, 15, 33])
    func aesRejectsLengthNotMultipleOfBlock(size: Int) {
        #expect(throws: KDBXError.corruptPayload("AES ciphertext length \(size)")) {
            try CipherEngine.decrypt([UInt8](repeating: 0, count: size), cipher: .aes256CBC, key: Self.nistKey, iv: Self.nistIV)
        }
    }

    @Test func rejectsWrongKeyOrIVLength() {
        #expect(throws: KDBXError.corruptPayload("key length 16")) {
            try CipherEngine.decrypt(Self.nistCipherPadded, cipher: .aes256CBC, key: Array(Self.nistKey.prefix(16)), iv: Self.nistIV)
        }
        #expect(throws: KDBXError.corruptPayload("IV length 16")) {
            try CipherEngine.decrypt([1, 2, 3], cipher: .chaCha20, key: Self.nistKey, iv: Self.nistIV)
        }
    }

    // MARK: Real KeePassXC file

    /// Decrypting the real AES payload must yield a gzip stream (KeePassXC compresses by default).
    @Test func realFixtureDecryptsToGzip() throws {
        let header = RealFixture.header
        let ciphertext = try KDBX4BlockStream.read(RealFixture.bytes, from: header.payloadOffset, keys: RealFixture.correctKeys)
        let plain = try CipherEngine.decrypt(ciphertext, cipher: header.cipher,
                                             key: RealFixture.correctKeys.encryptionKey, iv: header.encryptionIV)
        #expect(header.compression == .gzip)
        #expect(Array(plain.prefix(3)) == [0x1F, 0x8B, 0x08], "gzip magic and deflate method")
        #expect(plain.count < ciphertext.count && plain.count >= ciphertext.count - 16)
    }
}

extension CipherEngineTests {
    /// Builds a ciphertext whose decrypted final block ends with `padding`.
    static func ciphertext(endingWith padding: [UInt8]) throws -> [UInt8] {
        // Encrypt 32 bytes whose tail is the chosen padding; drop the valid pad block
        // that encryption appends so the chosen bytes become the final block.
        let body = [UInt8](repeating: 0xEE, count: 32 - padding.count) + padding
        return Array(try CipherEngine.encrypt(body, cipher: .aes256CBC, key: nistKey, iv: nistIV).prefix(32))
    }

    @Test(arguments: [
        [UInt8(0)],                            // n = 0
        [17],                                  // n > block size
        [3, 3, 2],                             // inconsistent bytes
        [0xEE, 4, 4, 4],                       // too few matching bytes
    ])
    func aesRejectsInvalidPadding(padding: [UInt8]) throws {
        let ct = try Self.ciphertext(endingWith: padding)
        #expect(throws: KDBXError.corruptPayload("AES decryption failed (padding)")) {
            try CipherEngine.decrypt(ct, cipher: .aes256CBC, key: Self.nistKey, iv: Self.nistIV)
        }
    }

    @Test func aesAcceptsFullPaddingBlock() throws {
        let ct = try Self.ciphertext(endingWith: [UInt8](repeating: 16, count: 16))
        #expect(try CipherEngine.decrypt(ct, cipher: .aes256CBC, key: Self.nistKey, iv: Self.nistIV)
                == [UInt8](repeating: 0xEE, count: 16))
    }
}
