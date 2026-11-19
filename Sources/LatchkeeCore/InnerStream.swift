import CryptoKit

/// Keystream for protected values in the XML (design item 19).
///
/// Values are XORed in document order; every protected value, including those
/// inside `History`, consumes keystream, so they must be processed in the order
/// they appear.
struct InnerStream {
    private var chaCha: ChaCha20

    init(cipher: InnerStreamCipher, key: [UInt8]) throws(KDBXError) {
        switch cipher {
        case .chaCha20:
            // KeePass: SHA-512(inner key); key = bytes 0..<32, nonce = bytes 32..<44.
            let digest = Array(SHA512.hash(data: key))
            chaCha = ChaCha20(key: Array(digest[0..<32]), nonce: Array(digest[32..<44]))
        case .salsa20:
            // Salsa20 inner streams are rare in KDBX 4 (KeePass and KeePassXC write
            // ChaCha20). Supported in a later change.
            throw .corruptPayload("Salsa20 inner stream is not supported yet")
        }
    }

    mutating func apply(_ bytes: inout [UInt8]) throws(KDBXError) {
        try chaCha.apply(&bytes)
    }
}
