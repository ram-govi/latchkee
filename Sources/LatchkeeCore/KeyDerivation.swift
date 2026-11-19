import CryptoKit
import Foundation

/// Keys derived from the master seed and the KDF output (design item 14).
///
/// - Encryption key = SHA-256(master seed ‖ transformed key)
/// - HMAC base key  = SHA-512(master seed ‖ transformed key ‖ 0x01)
/// - Block HMAC key = SHA-512(UInt64 LE block index ‖ HMAC base key)
/// - The header HMAC uses block index `UInt64.max`.
///
/// Keys are plain byte arrays for now; they move into `SecureBytes` once that
/// type exists (design item 9).
struct PayloadKeys: Sendable {
    let encryptionKey: [UInt8]
    let hmacBaseKey: [UInt8]

    init(masterSeed: [UInt8], transformedKey: [UInt8]) {
        encryptionKey = Array(SHA256.hash(data: masterSeed + transformedKey))
        hmacBaseKey = Array(SHA512.hash(data: masterSeed + transformedKey + [0x01]))
    }

    func blockHMACKey(index: UInt64) -> SymmetricKey {
        SymmetricKey(data: Array(SHA512.hash(data: index.littleEndianBytes + hmacBaseKey)))
    }

    static let headerBlockIndex = UInt64.max
}

extension KDBX4Header {
    /// Checks the header HMAC with keys derived from the user's credentials.
    ///
    /// The header SHA-256 was already verified while parsing, so the bytes are intact;
    /// an HMAC mismatch here means the password or key file is wrong.
    func verifyHMAC(with keys: PayloadKeys) throws(KDBXError) {
        let key = keys.blockHMACKey(index: PayloadKeys.headerBlockIndex)
        guard HMAC<SHA256>.isValidAuthenticationCode(headerHMAC, authenticating: headerBytes, using: key) else {
            throw .wrongCredentials
        }
    }
}
