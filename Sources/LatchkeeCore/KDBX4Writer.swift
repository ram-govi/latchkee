import CryptoKit
import Foundation
import Security

/// Write pipeline (design item 26, Write Safety steps 2–3): the reverse of
/// `KDBX4Reader`.
///
/// Every save uses fresh randomness: a new master seed, encryption IV, KDF salt
/// (or AES-KDF seed), and inner stream key, all from `SecRandomCopyBytes`. The
/// cipher, compression, KDF type and cost, custom data, unknown header fields,
/// and attachments are kept as the database was opened.
public enum KDBX4Writer {
    /// Changes to the database's settings. Nil keeps what the file had.
    struct Settings {
        var cipher: PayloadCipher?
        var compression: PayloadCompression?
        var kdf: KDFParameters?
        /// The largest decompressed payload a save may write: the reader's
        /// limit, so Latchkee never saves a file it can't reopen (Decision 14).
        /// Lowered by tests.
        var maxPayload = ZlibCodec.defaultMaxOutput
    }

    public static func serialize(_ document: KDBX4Document, key: CompositeKey) async throws(KDBXError) -> Data {
        try await serialize(document, key: key, settings: Settings())
    }

    static func serialize(_ document: KDBX4Document, key: CompositeKey,
                          settings: Settings) async throws(KDBXError) -> Data {
        let header = document.header
        let cipher = settings.cipher ?? header.cipher
        let compression = settings.compression ?? header.compression

        // 1. Fresh randomness.
        let masterSeed = try randomBytes(32)
        let iv = try randomBytes(cipher.ivLength)
        var kdfDictionary = settings.kdf.map(dictionary(for:)) ?? header.kdfDictionary
        kdfDictionary.set("S", .bytes(try randomBytes(32)))
        let kdf = try KDBX4Header.kdfParameters(from: kdfDictionary)
        // Compact a copy of the attachment pool (Decision 13); the in-memory
        // document is not changed.
        let (root, binaries) = AttachmentCompactor.compact(root: document.root, binaries: document.innerHeader.binaries)
        var inner = document.innerHeader
        inner.binaries = binaries
        inner.streamKey = try secureRandomBytes(64)

        // 2. Header and keys.
        let headerBytes = KDBX4Header.serializeFields(
            versionMinor: header.versionMinor, cipher: cipher, compression: compression,
            masterSeed: masterSeed, encryptionIV: iv, kdfDictionary: kdfDictionary,
            publicCustomData: header.publicCustomData, unknownFields: header.unknownFields)
        var transformed = try await KeyDerivationFunction.derive(key.compositeHash(), parameters: kdf)
        let keys = PayloadKeys(masterSeed: masterSeed, transformedKey: transformed)
        wipe(&transformed)
        let headerHash = Array(SHA256.hash(data: headerBytes))
        let headerHMAC = Array(HMAC<SHA256>.authenticationCode(
            for: headerBytes, using: keys.blockHMACKey(index: PayloadKeys.headerBlockIndex)))

        // 3. Payload: inner header + XML, compressed, encrypted, framed.
        var payload = inner.serialize()
        var xml = try XMLTreeWriter.write(root, innerHeader: inner)
        payload += xml
        wipe(&xml)
        guard payload.count <= settings.maxPayload else {
            wipe(&payload)
            throw .payloadTooLarge
        }
        var compressed = compression == .gzip ? ZlibCodec.deflate(payload) : payload
        wipe(&payload)
        let ciphertext: [UInt8]
        do {
            ciphertext = try CipherEngine.encrypt(compressed, cipher: cipher, key: keys.encryptionKey, iv: iv)
        } catch {
            wipe(&compressed)
            throw error
        }
        wipe(&compressed)
        let blocks = KDBX4BlockStream.write(ciphertext, keys: keys)
        return Data(headerBytes + headerHash + headerHMAC + blocks)
    }

    /// KDF parameters as KeePass writes them; the salt is replaced by the caller.
    static func dictionary(for kdf: KDFParameters) -> VariantDictionary {
        var dict = VariantDictionary()
        switch kdf {
        case let .argon2(variant, version, salt, iterations, memoryBytes, parallelism):
            let uuid = variant == .d ? KDFParameters.argon2dUUID : KDFParameters.argon2idUUID
            dict.set("$UUID", .bytes(uuid.bytes))
            dict.set("S", .bytes(salt))
            dict.set("P", .uint32(parallelism))
            dict.set("M", .uint64(memoryBytes))
            dict.set("I", .uint64(iterations))
            dict.set("V", .uint32(version.rawValue))
        case let .aesKDF(seed, rounds):
            dict.set("$UUID", .bytes(KDFParameters.aesKDFUUID.bytes))
            dict.set("R", .uint64(rounds))
            dict.set("S", .bytes(seed))
        }
        return dict
    }

    static func randomBytes(_ count: Int) throws(KDBXError) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
            throw .randomGenerationFailed
        }
        return bytes
    }

    /// Random bytes generated directly into `SecureBytes`.
    static func secureRandomBytes(_ count: Int) throws(KDBXError) -> SecureBytes {
        try SecureBytes(count: count) { (buffer: UnsafeMutableRawBufferPointer) throws(KDBXError) in
            guard let base = buffer.baseAddress,
                  SecRandomCopyBytes(kSecRandomDefault, count, base) == errSecSuccess else {
                throw .randomGenerationFailed
            }
        }
    }

    private static func wipe(_ bytes: inout [UInt8]) {
        for i in bytes.indices { bytes[i] = 0 }
    }
}
