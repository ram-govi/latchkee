import CryptoKit
import Foundation

/// The user's credentials for a database (design item 15, review fix 1.5).
///
/// The password is optional and distinct from an empty password:
/// - `nil`: no password component (keyfile-only databases)
/// - `""`: the component is SHA-256 of the empty string, as KeePass 2.x writes
///   when the password box is ticked but left empty
///
/// These open different databases, so callers must not convert one into the other.
public struct CompositeKey: Sendable {
    let passwordHash: SecureBytes?
    let keyFileKey: SecureBytes?
    /// Set when the key was restored from the Keychain (Touch ID); the
    /// components are then unknown and not needed.
    let storedHash: SecureBytes?

    /// - Parameters:
    ///   - password: the master password, or nil for no password component.
    ///   - keyFile: contents of the key file, if one is used.
    public init(password: String?, keyFile: Data? = nil) throws(KDBXError) {
        guard password != nil || keyFile != nil else {
            throw .invalidKeyFile("a password or a key file is required")
        }
        if let password {
            var hash = Array(SHA256.hash(data: Array(password.utf8)))
            passwordHash = SecureBytes(consuming: &hash)
        } else {
            passwordHash = nil
        }
        if let keyFile {
            var key = try Self.keyFileKey([UInt8](keyFile))
            keyFileKey = SecureBytes(consuming: &key)
        } else {
            keyFileKey = nil
        }
        storedHash = nil
    }

    /// A key restored from a hash saved by `compositeHash()` (Touch ID quick
    /// unlock, design item 31). The hash must be 32 bytes.
    public init(compositeHash: SecureBytes) throws(KDBXError) {
        guard compositeHash.count == 32 else {
            throw .invalidKeyFile("the saved key has the wrong length")
        }
        passwordHash = nil
        keyFileKey = nil
        storedHash = compositeHash
    }

    /// SHA-256 of the components in KeePass order (password, then key file).
    /// This is the input to the key derivation function, and what Touch ID saves.
    public func compositeHash() -> SecureBytes {
        if let storedHash { return storedHash.withUnsafeBytes { SecureBytes(copying: $0) } }
        var hasher = SHA256()
        passwordHash?.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        keyFileKey?.withUnsafeBytes { hasher.update(bufferPointer: $0) }
        var digest = Array(hasher.finalize())
        return SecureBytes(consuming: &digest)
    }

    /// The 32-byte key a key file contributes, following KeePass:
    /// 1. XML key file (version 1.0: base64 `<Data>`; version 2.0: hex `<Data>`
    ///    whose `Hash` attribute must equal the first 4 bytes of its SHA-256)
    /// 2. exactly 32 bytes: used as is
    /// 3. exactly 64 hexadecimal characters: decoded
    /// 4. anything else: SHA-256 of the file
    static func keyFileKey(_ bytes: [UInt8]) throws(KDBXError) -> [UInt8] {
        if let xml = try XMLKeyFile.parse(bytes) { return xml }
        if bytes.count == 32 { return bytes }
        if bytes.count == 64, let decoded = decodeHex(bytes) { return decoded }
        return Array(SHA256.hash(data: bytes))
    }

    static func decodeHex(_ ascii: some Collection<UInt8>) -> [UInt8]? {
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): c - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): c - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): c - UInt8(ascii: "A") + 10
            default: nil
            }
        }
        let chars = Array(ascii)
        guard chars.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(chars.count / 2)
        var i = 0
        while i < chars.count {
            guard let hi = nibble(chars[i]), let lo = nibble(chars[i + 1]) else { return nil }
            out.append(hi << 4 | lo)
            i += 2
        }
        return out
    }
}

/// KeePass XML key files. Returns nil when the file is not an XML key file, so
/// the caller falls back to the binary rules; throws when it is one but invalid.
enum XMLKeyFile {
    static func parse(_ bytes: [UInt8]) throws(KDBXError) -> [UInt8]? {
        // Cheap pre-check: XML key files start with "<" after optional BOM/whitespace.
        let first = bytes.drop { [0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF].contains($0) }.first
        guard first == UInt8(ascii: "<") else { return nil }
        guard !KDBX4XMLParser.prologHasDoctype(bytes, from: 0) else {
            throw .invalidKeyFile("the XML contains a document type declaration")
        }
        let reader = Reader()
        let parser = XMLParser(data: Data(bytes))
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), reader.isKeyFile else { return nil }

        let data = reader.data.filter { !$0.isWhitespace }
        switch reader.version.split(separator: ".").first {
        case "1":
            guard let decoded = Data(base64Encoded: data), decoded.count == 32 else {
                throw .invalidKeyFile("version 1.0 data is not 32 bytes of base64")
            }
            return [UInt8](decoded)
        case "2":
            guard let decoded = CompositeKey.decodeHex(Array(data.utf8)), decoded.count == 32 else {
                throw .invalidKeyFile("version 2.0 data is not 32 bytes of hex")
            }
            if let expected = reader.dataHash {
                let actual = SHA256.hash(data: decoded).prefix(4).map { String(format: "%02X", $0) }.joined()
                guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
                    throw .invalidKeyFile("the key data does not match its checksum")
                }
            }
            return decoded
        default:
            throw .invalidKeyFile("unsupported version \(reader.version)")
        }
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var path: [String] = []
        var version = ""
        var data = ""
        var dataHash: String?
        var isKeyFile: Bool { path.isEmpty && sawRoot }
        private var sawRoot = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            if path.isEmpty {
                guard name == "KeyFile" else { return parser.abortParsing() }
                sawRoot = true
            }
            path.append(name)
            if path == ["KeyFile", "Key", "Data"] { dataHash = attributes["Hash"] }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            switch path {
            case ["KeyFile", "Meta", "Version"]: version += string
            case ["KeyFile", "Key", "Data"]: data += string
            default: break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            path.removeLast()
        }
    }
}
