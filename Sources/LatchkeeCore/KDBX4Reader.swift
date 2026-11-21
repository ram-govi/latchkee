import Foundation

/// A decrypted KDBX 4 database: the parsed headers and the XML node tree.
public struct KDBX4Document: Sendable {
    public let header: KDBX4Header
    /// `var` so `TreeEditor` can append to the attachment pool (Decision 13).
    public var innerHeader: InnerHeader
    /// The tree edits change and saving writes (Decision 6).
    public var root: KDBXNode
}

/// Read pipeline (design item 25): header → key derivation → header HMAC →
/// HMAC blocks → decryption → decompression → inner header → XML.
///
/// Each stage only sees data the previous stage authenticated. Intermediate
/// plaintext buffers are zeroed as soon as the next stage has its copy.
public enum KDBX4Reader {
    public static func open(data: Data, key: CompositeKey) async throws(KDBXError) -> KDBX4Document {
        let bytes = [UInt8](data)
        let header = try KDBX4Header(parsing: bytes)
        guard !Task.isCancelled else { throw .cancelled }

        var transformed = try await KeyDerivationFunction.derive(key.compositeHash(), parameters: header.kdf)
        guard !Task.isCancelled else {
            wipe(&transformed)
            throw .cancelled
        }
        let keys = PayloadKeys(masterSeed: header.masterSeed, transformedKey: transformed)
        wipe(&transformed)

        try header.verifyHMAC(with: keys)
        var ciphertext = try KDBX4BlockStream.read(bytes, from: header.payloadOffset, keys: keys)
        var compressed = try CipherEngine.decrypt(ciphertext, cipher: header.cipher,
                                                  key: keys.encryptionKey, iv: header.encryptionIV)
        wipe(&ciphertext)
        var payload: [UInt8]
        do {
            payload = try ZlibCodec.decompressPayload(compressed, compression: header.compression)
        } catch {
            wipe(&compressed)
            throw error
        }
        // With no compression, `payload` shares storage with `compressed`; drop that
        // reference instead of wiping it, or copy-on-write would leave the original
        // buffer un-wiped while `payload`'s copy is cleared.
        if header.compression == .none { compressed = [] } else { wipe(&compressed) }
        defer { wipe(&payload) }

        let inner = try InnerHeader(parsing: payload)
        // XMLParser autoreleases a string per callback; drain them before the
        // tree is copied, so the copy lands on pages free of parse leftovers.
        let parsed = autoreleasepool {
            Result { () throws(KDBXError) in
                try KDBX4XMLParser.parse(payload, from: inner.xmlOffset, innerHeader: inner)
            }
        }
        let root = try parsed.get().compacted()
        return KDBX4Document(header: header, innerHeader: inner, root: root)
    }

    private static func wipe(_ bytes: inout [UInt8]) {
        for i in bytes.indices { bytes[i] = 0 }
    }
}
