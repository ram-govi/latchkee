import CryptoKit
import Foundation
import Testing
@testable import LatchkeeCore

@Suite("Composite key")
struct CompositeKeyTests {
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    @Test func passwordOnlyMatchesKeePass() throws {
        let key = try CompositeKey(password: "test")
        #expect(key.compositeHash().unsafeCopy() == hex("954d5a49fd70d9b8bcdb35d252267829957f7ef7fa6c74f88419bdc5e82209f4"))
    }

    /// An empty password is a real component; it differs from having no password.
    @Test func emptyPasswordIsNotNoPassword() throws {
        let empty = try CompositeKey(password: "")
        #expect(empty.compositeHash().unsafeCopy() == hex("5df6e0e2761359d30a8275058e299fcc0381534545f55cf43e41983f5d4c9456"))
        let file = Data([UInt8](repeating: 7, count: 32))
        #expect(try CompositeKey(password: "", keyFile: file).compositeHash()
                != CompositeKey(password: nil, keyFile: file).compositeHash())
    }

    @Test func requiresPasswordOrKeyFile() {
        #expect(throws: KDBXError.invalidKeyFile("a password or a key file is required")) {
            try CompositeKey(password: nil)
        }
    }

    @Test func passwordAndKeyFileAreHashedInOrder() throws {
        let file = Data([UInt8](repeating: 7, count: 32))
        let expected = Array(SHA256.hash(data: Array(SHA256.hash(data: Array("pw".utf8))) + [UInt8](repeating: 7, count: 32)))
        #expect(try CompositeKey(password: "pw", keyFile: file).compositeHash().unsafeCopy() == expected)
    }

    // MARK: Key file kinds (values from Python / shasum)

    @Test func binary32KeyFileIsUsedAsIs() throws {
        #expect(try CompositeKey.keyFileKey([UInt8](Self.fixture("keyfile-binary32.key")))
                == hex("ad6549d6ed92aa1b71c467a83ebe13e5d8feafc2f3c9950c89811efee0e5e703"))
    }

    @Test func hex64KeyFileIsDecoded() throws {
        #expect(try CompositeKey.keyFileKey([UInt8](Self.fixture("keyfile-hex64.key")))
                == hex("776231cbe0a510b5565af6e861c0d7945698e9dd6f101a9b054b89f3daa026b7"))
    }

    @Test func arbitraryKeyFileIsHashed() throws {
        #expect(try CompositeKey.keyFileKey([UInt8](Self.fixture("keyfile-arbitrary.bin")))
                == hex("2b58b623e767061e4493cf0b2405004e675d919179331bfcd93fa1362bdbbcf2"))
    }

    @Test func xmlV2KeyFileFromKeePassXC() throws {
        #expect(try CompositeKey.keyFileKey([UInt8](Self.fixture("keyfile-xml.keyx")))
                == hex("d3e52ea40747938d11ad163a9f309efae80cce90a485d898de09dfbd8977a553"))
    }

    @Test func xmlV2WithWrongHashIsRejected() throws {
        let text = try #require(String(data: try Self.fixture("keyfile-xml.keyx"), encoding: .utf8))
        let tampered = text.replacingOccurrences(of: "1C537EBD", with: "00000000")
        #expect(throws: KDBXError.invalidKeyFile("the key data does not match its checksum")) {
            try CompositeKey.keyFileKey(Array(tampered.utf8))
        }
    }

    @Test func xmlV1KeyFile() throws {
        let key = [UInt8](repeating: 0x42, count: 32)
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <KeyFile><Meta><Version>1.00</Version></Meta><Key><Data>\(Data(key).base64EncodedString())</Data></Key></KeyFile>
        """
        #expect(try CompositeKey.keyFileKey(Array(xml.utf8)) == key)
    }

    @Test func xmlWithDoctypeIsRejected() {
        let xml = #"<?xml version="1.0"?><!DOCTYPE KeyFile [<!ENTITY x SYSTEM "file:///etc/passwd">]><KeyFile/>"#
        #expect(throws: KDBXError.invalidKeyFile("the XML contains a document type declaration")) {
            try CompositeKey.keyFileKey(Array(xml.utf8))
        }
    }

    /// XML that is not a KeePass key file is treated as an ordinary file and hashed.
    @Test func otherXMLIsHashed() throws {
        let xml = Array("<note>hello</note>".utf8)
        #expect(try CompositeKey.keyFileKey(xml) == Array(SHA256.hash(data: xml)))
    }

    @Test func sixtyFourNonHexBytesAreHashed() throws {
        let bytes = [UInt8](repeating: UInt8(ascii: "z"), count: 64)
        #expect(try CompositeKey.keyFileKey(bytes) == Array(SHA256.hash(data: bytes)))
    }
}

@Suite("Key derivation function")
struct KeyDerivationFunctionTests {
    static let composite = hex("954d5a49fd70d9b8bcdb35d252267829957f7ef7fa6c74f88419bdc5e82209f4")

    /// Expected values from Python `cryptography` (AES-256-ECB, n rounds, then SHA-256).
    @Test(arguments: [
        (UInt64(1), "508f9e40ed0491e8d0d08eb7097981cbe853abfe2e8afe163209a1306626f41a"),
        (1000, "9983aded9d482cd7a88b9d7497d42f5728ed01c050dca6aa203816d47d1cce37"),
    ])
    func aesKDFMatchesReference(rounds: UInt64, expected: String) throws {
        let out = try KeyDerivationFunction.aesKDF(Self.composite, seed: [UInt8](repeating: 0x5A, count: 32), rounds: rounds)
        #expect(out == hex(expected))
    }

    @Test func dispatchesToAESKDF() async throws {
        let out = try await KeyDerivationFunction.derive(
            SecureBytes(copying: Self.composite),
            parameters: .aesKDF(seed: [UInt8](repeating: 0x5A, count: 32), rounds: 1000))
        #expect(out == hex("9983aded9d482cd7a88b9d7497d42f5728ed01c050dca6aa203816d47d1cce37"))
    }
}

@Suite("KDBX4Reader")
struct KDBX4ReaderTests {
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    @Test func opensRealKeePassXCDatabase() async throws {
        let document = try await KDBX4Reader.open(data: Self.fixture("kxc-argon2d-aes.kdbx"), key: CompositeKey(password: "test"))
        #expect(document.header.versionMajor == 4)
        #expect(document.innerHeader.streamCipher == .chaCha20)
        #expect(document.root.node(at: ["Meta", "Generator"])?.text == "KeePassXC")
        let entry = try #require(document.root.node(at: ["Root", "Group", "Entry"]))
        #expect(entry.entryValue("Title")?.text == "google.com")
        guard case .protected(let password)? = entry.entryValue("Password")?.content else {
            Issue.record("password not protected")
            return
        }
        #expect(Array(SHA256.hash(data: password.unsafeCopy()))
                == hex("da2dbd8f847ed540bfdffe37cca09430ecfd26911267e450efd2d78a817f6d01"))
    }

    @Test func wrongPasswordIsReported() async throws {
        let data = try Self.fixture("kxc-argon2d-aes.kdbx")
        await #expect(throws: KDBXError.wrongCredentials) {
            try await KDBX4Reader.open(data: data, key: CompositeKey(password: "nope"))
        }
    }

    @Test func passwordPlusKeyFileIsWrongForPasswordOnlyDatabase() async throws {
        let data = try Self.fixture("kxc-argon2d-aes.kdbx")
        await #expect(throws: KDBXError.wrongCredentials) {
            try await KDBX4Reader.open(data: data, key: CompositeKey(password: "test", keyFile: Self.fixture("keyfile-binary32.key")))
        }
    }

    @Test func kdbx31IsRejectedBeforeKeyDerivation() async throws {
        let data = try Self.fixture("kdbx31-kxc-aeskdf.kdbx")
        await #expect(throws: KDBXError.unsupportedVersion(major: 3, minor: 1)) {
            try await KDBX4Reader.open(data: data, key: CompositeKey(password: "test"))
        }
    }

    @Test func cancelledBeforeStartReportsCancelled() async throws {
        let data = try Self.fixture("kxc-argon2d-aes.kdbx")
        let key = try CompositeKey(password: "test")
        // Untyped throws: a typed-throws Task closure crashes the Swift 6.4.2 compiler (IRGen).
        let task = Task { try await KDBX4Reader.open(data: data, key: key) }
        task.cancel()
        await #expect(throws: KDBXError.cancelled) { try await task.value }
    }

    @Test func keyRestoredFromSavedHashOpensTheFixture() async throws {
        let hash = try CompositeKey(password: "test").compositeHash()
        let document = try await KDBX4Reader.open(data: Self.fixture("kxc-argon2d-aes.kdbx"),
                                                  key: CompositeKey(compositeHash: hash))
        #expect(document.root.name == "KeePassFile")
    }
}
