import Foundation

/// Errors shown to the user or used to choose a fallback. Messages are plain English
/// and say what the user can do (design item 11, Decision 11, Non-Goal 2).
public enum KDBXError: Error, Equatable, Sendable {
    case wrongCredentials
    case invalidKeyFile(String)
    case cancelled
    case notKeePassFile
    case legacyKDB
    case unsupportedVersion(major: UInt16, minor: UInt16)
    case unsupportedCipher(uuid: UUID)
    case unsupportedKDF(uuid: UUID)
    case invalidKDFParameters(String)
    case corruptHeader(String)
    case blockHMACMismatch(index: UInt64)
    case corruptPayload(String)
    case gzipCRCMismatch
    case malformedXML(line: Int)
    /// A value holds a control character XML 1.0 can't represent; saving it
    /// would produce a file no KeePass client can read.
    case unwritableCharacter(element: String)
    /// The system random number generator failed; nothing was written.
    case randomGenerationFailed
    /// The decompressed database would be over the reader's 512 MiB limit, so
    /// the saved file could not be reopened (Decision 14); nothing was written.
    case payloadTooLarge

    static let twofishUUID = UUID(uuidString: "AD68F29F-576F-4BB9-A36A-D47AF965346C")!

    public var userMessage: String {
        switch self {
        case .wrongCredentials:
            "The master password or key file is wrong."
        case .invalidKeyFile(let detail):
            "The key file can't be used (\(detail))."
        case .cancelled:
            "Unlocking was cancelled."
        case .notKeePassFile:
            "This is not a KeePass database file."
        case .legacyKDB:
            "This is a KeePass 1.x (.kdb) file. Import it into KeePassXC or KeePass 2.x, save it as KDBX 4, and open that file."
        case .unsupportedVersion(3, _):
            "This database uses the older KDBX 3.1 format. Make a backup, then convert it to KDBX 4 in KeePassXC or KeePass 2.x (choose Argon2 as the key derivation function in the database security settings) and open it again. Before converting, check that every other app you use with this database supports KDBX 4."
        case let .unsupportedVersion(major, minor):
            "This database uses KDBX \(major).\(minor), which this app does not support."
        case .unsupportedCipher(let uuid) where uuid == Self.twofishUUID:
            "This database is encrypted with Twofish, which this app does not support. Change the encryption to AES-256 or ChaCha20 in KeePassXC and save it."
        case .unsupportedCipher:
            "This database uses an encryption algorithm this app does not support."
        case .unsupportedKDF:
            "This database uses a key derivation function this app does not support. Use Argon2d, Argon2id, or AES-KDF."
        case .invalidKDFParameters(let detail):
            "The database's key derivation settings are invalid (\(detail))."
        case .corruptHeader(let detail):
            "The database file is damaged (header: \(detail))."
        case .blockHMACMismatch:
            "The database file is damaged or was modified (data block check failed)."
        case .corruptPayload(let detail):
            "The database file is damaged (data: \(detail))."
        case .gzipCRCMismatch:
            "The database file is damaged (decompression check failed)."
        case .malformedXML(let line):
            "The database contents are damaged (XML error near line \(line))."
        case .randomGenerationFailed:
            "The database could not be saved because the system's random number generator failed. Try again."
        case .payloadTooLarge:
            "The database is too large to save (over 512 MiB). Remove large attachments and save again."
        case .unwritableCharacter(let element):
            "A \(element) value contains an invisible control character that can't be saved. Remove it and save again."
        }
    }
}
