import CryptoKit

/// Keystream for protected values in the XML (design item 19).
///
/// Values are XORed in document order; every protected value, including those
/// inside `History`, consumes keystream, so they must be processed in the order
/// they appear. Call `wipe()` when done, so the cipher state does not outlive
/// the parse or write.
struct InnerStream {
    private var chaCha: ChaCha20

    init(cipher: InnerStreamCipher, key: SecureBytes) throws(KDBXError) {
        switch cipher {
        case .chaCha20:
            // KeePass: SHA-512(inner key); key = bytes 0..<32, nonce = bytes 32..<44.
            // The `SHA512.Digest` value itself cannot be wiped (Known Limits); the
            // arrays copied from it are.
            var digest = key.withUnsafeBytes { Array(SHA512.hash(data: $0)) }
            var chaKey = Array(digest[0..<32])
            var nonce = Array(digest[32..<44])
            chaCha = ChaCha20(key: chaKey, nonce: nonce)
            Self.wipe(&digest)
            Self.wipe(&chaKey)
            Self.wipe(&nonce)
        case .salsa20:
            // Salsa20 inner streams are rare in KDBX 4 (KeePass and KeePassXC write
            // ChaCha20). Supported in a later change.
            throw .corruptPayload("Salsa20 inner stream is not supported yet")
        }
    }

    mutating func apply(_ bytes: inout [UInt8]) throws(KDBXError) {
        try chaCha.apply(&bytes)
    }

    /// Zeroes the cipher state and buffered keystream.
    mutating func wipe() {
        chaCha.wipe()
    }

    private static func wipe(_ bytes: inout [UInt8]) {
        for i in bytes.indices { bytes[i] = 0 }
    }
}
