import CommonCrypto

/// Outer payload encryption (design item 18): AES-256-CBC with PKCS#7 padding via
/// CommonCrypto, and RFC 7539 ChaCha20 with the block counter starting at 0.
///
/// Callers decrypt only after `KDBX4BlockStream.read` has authenticated the
/// ciphertext, so a padding error here means a damaged or non-conforming file,
/// never a wrong password.
enum CipherEngine {
    static func decrypt(_ ciphertext: [UInt8], cipher: PayloadCipher, key: [UInt8], iv: [UInt8]) throws(KDBXError) -> [UInt8] {
        guard key.count == 32 else { throw .corruptPayload("key length \(key.count)") }
        guard iv.count == cipher.ivLength else { throw .corruptPayload("IV length \(iv.count)") }
        switch cipher {
        case .aes256CBC:
            guard !ciphertext.isEmpty, ciphertext.count % kCCBlockSizeAES128 == 0 else {
                throw .corruptPayload("AES ciphertext length \(ciphertext.count)")
            }
            return try aesCBC(CCOperation(kCCDecrypt), ciphertext, key: key, iv: iv)
        case .chaCha20:
            var bytes = ciphertext
            var stream = ChaCha20(key: key, nonce: iv)
            defer { stream.wipe() }
            try stream.apply(&bytes)
            return bytes
        }
    }

    /// Used by the Phase 3 writer and by tests.
    static func encrypt(_ plaintext: [UInt8], cipher: PayloadCipher, key: [UInt8], iv: [UInt8]) throws(KDBXError) -> [UInt8] {
        precondition(key.count == 32 && iv.count == cipher.ivLength)
        switch cipher {
        case .aes256CBC:
            return try aesCBC(CCOperation(kCCEncrypt), plaintext, key: key, iv: iv)
        case .chaCha20:
            var bytes = plaintext
            var stream = ChaCha20(key: key, nonce: iv)
            defer { stream.wipe() }
            try stream.apply(&bytes)
            return bytes
        }
    }

    /// Runs AES-256-CBC with no padding in CommonCrypto; padding is added and checked
    /// here instead, because CommonCrypto's PKCS#7 removal accepts invalid padding
    /// (for example a final byte of 17) and then returns the padding as data.
    private static func aesCBC(_ operation: CCOperation, _ input: [UInt8], key: [UInt8], iv: [UInt8]) throws(KDBXError) -> [UInt8] {
        let block = kCCBlockSizeAES128
        let decrypting = operation == CCOperation(kCCDecrypt)
        var source = input
        if !decrypting {
            let pad = block - input.count % block
            source += [UInt8](repeating: UInt8(pad), count: pad)
        }
        var output = [UInt8](repeating: 0, count: source.count)
        var moved = 0
        let status = output.withUnsafeMutableBytes { out in
            CCCrypt(operation, CCAlgorithm(kCCAlgorithmAES), CCOptions(0),
                    key, key.count, iv, source, source.count,
                    out.baseAddress, out.count, &moved)
        }
        if !decrypting { for i in source.indices { source[i] = 0 } }
        guard status == kCCSuccess, moved == output.count else {
            wipe(&output)
            throw .corruptPayload(decrypting ? "AES decryption failed" : "AES encryption failed")
        }
        guard decrypting else { return output }

        // Strict PKCS#7: last byte n is 1...16 and the last n bytes all equal n.
        let n = Int(output[output.count - 1])
        guard (1...block).contains(n), output.suffix(n).allSatisfy({ $0 == UInt8(n) }) else {
            wipe(&output)
            throw .corruptPayload("AES decryption failed (padding)")
        }
        for i in (output.count - n)..<output.count { output[i] = 0 }
        output.removeLast(n)
        return output
    }

    private static func wipe(_ bytes: inout [UInt8]) {
        for i in bytes.indices { bytes[i] = 0 }
    }
}
