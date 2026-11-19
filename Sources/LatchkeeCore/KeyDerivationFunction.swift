import CommonCrypto
import CryptoKit

/// Turns the composite key into the transformed key (design item 16).
///
/// Runs off the calling actor in a detached task. libargon2 cannot be interrupted,
/// so cancellation is honoured before and after derivation, not during it.
enum KeyDerivationFunction {
    static func derive(_ composite: SecureBytes, parameters: KDFParameters) async throws(KDBXError) -> [UInt8] {
        let result = await Task.detached(priority: .userInitiated) { () -> Result<[UInt8], KDBXError> in
            do throws(KDBXError) {
                return .success(try deriveSync(composite, parameters: parameters))
            } catch {
                return .failure(error)
            }
        }.value
        return try result.get()
    }

    static func deriveSync(_ composite: SecureBytes, parameters: KDFParameters) throws(KDBXError) -> [UInt8] {
        var input = composite.unsafeCopy()
        defer { for i in input.indices { input[i] = 0 } }
        switch parameters {
        case let .argon2(variant, version, salt, iterations, memoryBytes, parallelism):
            // Ranges were validated when the header was parsed.
            do {
                return try Argon2Raw.hash(
                    variant: variant, version: version, password: input, salt: salt,
                    iterations: UInt32(iterations), memoryKiB: UInt32(memoryBytes / 1024),
                    parallelism: parallelism, length: 32)
            } catch {
                throw .invalidKDFParameters("Argon2: \(error.description)")
            }
        case let .aesKDF(seed, rounds):
            return try aesKDF(input, seed: seed, rounds: rounds)
        }
    }

    /// AES-KDF: encrypt both 16-byte halves of the key `rounds` times with
    /// AES-256-ECB keyed by `seed`, then SHA-256.
    static func aesKDF(_ key: [UInt8], seed: [UInt8], rounds: UInt64) throws(KDBXError) -> [UInt8] {
        precondition(key.count == 32 && seed.count == 32)
        var cryptor: CCCryptorRef?
        let created = CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                                      CCOptions(kCCOptionECBMode), seed, seed.count, nil, &cryptor)
        guard created == kCCSuccess, let cryptor else { throw .invalidKDFParameters("AES-KDF setup failed") }
        defer { CCCryptorRelease(cryptor) }

        var a = key
        var b = [UInt8](repeating: 0, count: 32)
        defer {
            for i in a.indices { a[i] = 0 }
            for i in b.indices { b[i] = 0 }
        }
        var moved = 0
        var round: UInt64 = 0
        while round < rounds {
            let status = a.withUnsafeBytes { src in
                b.withUnsafeMutableBytes { dst in
                    CCCryptorUpdate(cryptor, src.baseAddress, 32, dst.baseAddress, 32, &moved)
                }
            }
            guard status == kCCSuccess, moved == 32 else { throw .invalidKDFParameters("AES-KDF round failed") }
            swap(&a, &b)
            round += 1
        }
        return Array(SHA256.hash(data: a))
    }
}
