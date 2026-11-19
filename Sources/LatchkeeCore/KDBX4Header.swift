import CryptoKit
import Foundation

/// Outer payload cipher named by header field 2.
public enum PayloadCipher: Equatable, Sendable {
    case aes256CBC
    case chaCha20

    static let aesUUID = UUID(uuidString: "31C1F2E6-BF71-4350-BE58-05216AFC5AFF")!
    static let chaCha20UUID = UUID(uuidString: "D6038A2B-8B6F-4CB5-A524-339A31DBB59A")!

    /// Required length of the encryption IV (header field 7).
    var ivLength: Int {
        switch self {
        case .aes256CBC: 16
        case .chaCha20: 12
        }
    }
}

/// Payload compression named by header field 3.
public enum PayloadCompression: UInt32, Equatable, Sendable {
    case none = 0
    case gzip = 1
}

/// Key derivation settings from header field 11. The original dictionary is kept in
/// `KDBX4Header.kdfDictionary` so unknown keys survive a save.
public enum KDFParameters: Equatable, Sendable {
    case argon2(variant: Argon2Variant, version: Argon2Version, salt: [UInt8],
                iterations: UInt64, memoryBytes: UInt64, parallelism: UInt32)
    case aesKDF(seed: [UInt8], rounds: UInt64)

    static let argon2dUUID = UUID(uuidString: "EF636DDF-8C29-444B-91F7-A9A403E30A0C")!
    static let argon2idUUID = UUID(uuidString: "9E298B19-56DB-4773-B23D-FC3EC6F0A1E6")!
    /// AES-KDF as written by KeePass 2.x for KDBX 4.
    static let aesKDFUUID = UUID(uuidString: "C9D9F39A-628A-4460-BF74-0D08C18A4FEA")!
    /// AES-KDF UUID that KeePassXC writes when a KDBX 3.1 database is upgraded.
    static let aesKDFLegacyUUID = UUID(uuidString: "7C02BB82-79A7-4AC0-927D-114A00648238")!
}

/// Parsed KDBX 4.x outer header (design item 12).
///
/// Parsing checks the signature and version first, then reads the TLV fields and
/// verifies the header's SHA-256. The header HMAC needs the derived key, so it is
/// returned in `headerHMAC` and checked later by the reader.
public struct KDBX4Header: Equatable, Sendable {
    public struct Field: Equatable, Sendable {
        public let id: UInt8
        public let value: [UInt8]
    }

    public let versionMajor: UInt16
    public let versionMinor: UInt16
    public let cipher: PayloadCipher
    public let compression: PayloadCompression
    public let masterSeed: [UInt8]
    public let encryptionIV: [UInt8]
    public let kdf: KDFParameters
    public let kdfDictionary: VariantDictionary
    public let publicCustomData: VariantDictionary?
    /// Fields this version does not interpret, kept in order for writing back.
    public let unknownFields: [Field]
    /// Exact header bytes from the signature through the end-of-header field;
    /// the SHA-256 and HMAC are computed over these.
    public let headerBytes: [UInt8]
    public let headerHMAC: [UInt8]
    /// Offset of the first HMAC block of the encrypted payload.
    public let payloadOffset: Int

    static let signature1: UInt32 = 0x9AA2_D903
    static let signature2KDBX: UInt32 = 0xB54B_FB67
    static let signature2KDB: UInt32 = 0xB54B_FB65
    static let signature2KDBXPreRelease: UInt32 = 0xB54B_FB66

    enum FieldID: UInt8 {
        case end = 0
        case cipherID = 2
        case compressionFlags = 3
        case masterSeed = 4
        case encryptionIV = 7
        case kdfParameters = 11
        case publicCustomData = 12
    }

    public init(parsing data: Data) throws(KDBXError) {
        try self.init(parsing: [UInt8](data))
    }

    public init(parsing bytes: [UInt8]) throws(KDBXError) {
        var reader = ByteReader(bytes)

        // 1. Signature and version, before anything else.
        guard bytes.count >= 12 else { throw .notKeePassFile }
        let sig1 = try reader.readUInt32("signature")
        let sig2 = try reader.readUInt32("signature")
        guard sig1 == Self.signature1 else { throw .notKeePassFile }
        switch sig2 {
        case Self.signature2KDBX: break
        case Self.signature2KDB: throw .legacyKDB
        case Self.signature2KDBXPreRelease: throw .unsupportedVersion(major: 1, minor: 0)
        default: throw .notKeePassFile
        }
        let minor = try reader.readUInt16("version")
        let major = try reader.readUInt16("version")
        guard major == 4, minor <= 1 else {
            throw .unsupportedVersion(major: major, minor: minor)
        }
        versionMajor = major
        versionMinor = minor

        // 2. TLV fields: 1-byte id, 4-byte length, value.
        var cipherValue: [UInt8]?
        var compressionValue: [UInt8]?
        var seed: [UInt8]?
        var iv: [UInt8]?
        var kdfValue: [UInt8]?
        var customValue: [UInt8]?
        var unknown: [Field] = []
        while true {
            let id = try reader.readUInt8("field id")
            let length = try reader.readUInt32("field \(id) length")
            guard length <= UInt32(Int32.max) else { throw .corruptHeader("field \(id) length \(length)") }
            let value = try reader.read(Int(length), "field \(id)")
            switch FieldID(rawValue: id) {
            case .end: break
            case .cipherID: cipherValue = value
            case .compressionFlags: compressionValue = value
            case .masterSeed: seed = value
            case .encryptionIV: iv = value
            case .kdfParameters: kdfValue = value
            case .publicCustomData: customValue = value
            case nil: unknown.append(Field(id: id, value: value))
            }
            if id == FieldID.end.rawValue { break }
        }
        let headerEnd = reader.offset
        headerBytes = Array(bytes[0..<headerEnd])

        // 3. Header integrity: SHA-256 must match before any field is trusted further.
        let storedHash = try reader.read(32, "header SHA-256")
        headerHMAC = try reader.read(32, "header HMAC")
        payloadOffset = reader.offset
        guard Array(SHA256.hash(data: headerBytes)) == storedHash else {
            throw .corruptHeader("SHA-256 mismatch")
        }

        // 4. Required fields.
        guard let cipherValue else { throw .corruptHeader("missing cipher") }
        guard let compressionValue else { throw .corruptHeader("missing compression flags") }
        guard let seed else { throw .corruptHeader("missing master seed") }
        guard let iv else { throw .corruptHeader("missing encryption IV") }
        guard let kdfValue else { throw .corruptHeader("missing KDF parameters") }

        guard cipherValue.count == 16 else { throw .corruptHeader("cipher id length \(cipherValue.count)") }
        let cipherUUID = UUID(bytes: cipherValue)
        switch cipherUUID {
        case PayloadCipher.aesUUID: cipher = .aes256CBC
        case PayloadCipher.chaCha20UUID: cipher = .chaCha20
        default: throw .unsupportedCipher(uuid: cipherUUID)
        }

        guard compressionValue.count == 4,
              let compression = PayloadCompression(rawValue: UInt32(littleEndian: compressionValue))
        else { throw .corruptHeader("compression flags") }
        self.compression = compression

        guard seed.count == 32 else { throw .corruptHeader("master seed length \(seed.count)") }
        masterSeed = seed
        guard iv.count == cipher.ivLength else { throw .corruptHeader("IV length \(iv.count)") }
        encryptionIV = iv

        kdfDictionary = try VariantDictionary(parsing: kdfValue)
        kdf = try Self.kdfParameters(from: kdfDictionary)
        publicCustomData = try customValue.map { bytes throws(KDBXError) in try VariantDictionary(parsing: bytes) }
        unknownFields = unknown
    }

    /// Header bytes from the signature through the end-of-header field, in
    /// KeePass's field order: cipher, compression, master seed, IV, KDF
    /// parameters, public custom data, then fields this version doesn't know.
    static func serializeFields(versionMinor: UInt16, cipher: PayloadCipher, compression: PayloadCompression,
                                masterSeed: [UInt8], encryptionIV: [UInt8], kdfDictionary: VariantDictionary,
                                publicCustomData: VariantDictionary?, unknownFields: [Field]) -> [UInt8] {
        var out = signature1.littleEndianBytes + signature2KDBX.littleEndianBytes
            + versionMinor.littleEndianBytes + UInt16(4).littleEndianBytes
        func field(_ id: UInt8, _ value: [UInt8]) {
            out += [id] + UInt32(value.count).littleEndianBytes + value
        }
        let cipherUUID = cipher == .aes256CBC ? PayloadCipher.aesUUID : PayloadCipher.chaCha20UUID
        field(FieldID.cipherID.rawValue, cipherUUID.bytes)
        field(FieldID.compressionFlags.rawValue, compression.rawValue.littleEndianBytes)
        field(FieldID.masterSeed.rawValue, masterSeed)
        field(FieldID.encryptionIV.rawValue, encryptionIV)
        field(FieldID.kdfParameters.rawValue, kdfDictionary.serialize())
        if let publicCustomData { field(FieldID.publicCustomData.rawValue, publicCustomData.serialize()) }
        for extra in unknownFields { field(extra.id, extra.value) }
        field(FieldID.end.rawValue, Array("\r\n\r\n".utf8))
        return out
    }

    static func kdfParameters(from dict: VariantDictionary) throws(KDBXError) -> KDFParameters {
        guard case .bytes(let uuidBytes) = dict["$UUID"], uuidBytes.count == 16 else {
            throw .invalidKDFParameters("missing $UUID")
        }
        let uuid = UUID(bytes: uuidBytes)
        switch uuid {
        case KDFParameters.argon2dUUID, KDFParameters.argon2idUUID:
            let variant: Argon2Variant = uuid == KDFParameters.argon2dUUID ? .d : .id
            guard case .bytes(let salt) = dict["S"], salt.count >= 8 else {
                throw .invalidKDFParameters("Argon2 salt")
            }
            guard case .uint64(let iterations) = dict["I"], iterations >= 1, iterations <= UInt64(UInt32.max) else {
                throw .invalidKDFParameters("Argon2 iterations")
            }
            guard case .uint64(let memory) = dict["M"], memory >= 8 * 1024, memory / 1024 <= UInt64(UInt32.max) else {
                throw .invalidKDFParameters("Argon2 memory")
            }
            guard case .uint32(let parallelism) = dict["P"], parallelism >= 1, parallelism <= 0xFF_FFFF else {
                throw .invalidKDFParameters("Argon2 parallelism")
            }
            guard case .uint32(let rawVersion) = dict["V"], let version = Argon2Version(rawValue: rawVersion) else {
                throw .unsupportedKDF(uuid: uuid)
            }
            return .argon2(variant: variant, version: version, salt: salt,
                           iterations: iterations, memoryBytes: memory, parallelism: parallelism)
        case KDFParameters.aesKDFUUID, KDFParameters.aesKDFLegacyUUID:
            guard case .bytes(let seed) = dict["S"], seed.count == 32 else {
                throw .invalidKDFParameters("AES-KDF seed")
            }
            guard case .uint64(let rounds) = dict["R"] else {
                throw .invalidKDFParameters("AES-KDF rounds")
            }
            return .aesKDF(seed: seed, rounds: rounds)
        default:
            throw .unsupportedKDF(uuid: uuid)
        }
    }
}

extension UUID {
    /// Builds a UUID from 16 bytes in on-disk order. Caller checks the length.
    init(bytes: [UInt8]) {
        precondition(bytes.count == 16)
        self = UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    var bytes: [UInt8] {
        withUnsafeBytes(of: uuid) { Array($0) }
    }
}
