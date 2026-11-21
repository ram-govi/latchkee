import CryptoKit
import Foundation
@testable import LatchkeeCore
import Testing

@Suite("KDBX4 writer")
struct KDBX4WriterTests {
    /// Cheap Argon2 so tests that save and reopen several times stay fast.
    static let fastArgon2 = KDFParameters.argon2(variant: .id, version: .v13, salt: Array(repeating: 0, count: 32),
                                                 iterations: 2, memoryBytes: 1024 * 1024, parallelism: 1)

    /// The fixture's own Argon2 settings are slow in debug builds; open it once.
    static let fixture = Task {
        try await KDBX4Reader.open(data: CompositeKeyTests.fixture("kxc-argon2d-aes.kdbx"),
                                   key: CompositeKey(password: "test"))
    }

    private func openFixture() async throws -> KDBX4Document {
        try await Self.fixture.value
    }

    private func saveAndReopen(_ document: KDBX4Document, settings: KDBX4Writer.Settings = .init(kdf: fastArgon2),
                               password: String = "test") async throws -> (Data, KDBX4Document) {
        let data = try await KDBX4Writer.serialize(document, key: CompositeKey(password: password), settings: settings)
        return (data, try await KDBX4Reader.open(data: data, key: CompositeKey(password: password)))
    }

    @Test func savedFileReopensWithTheSameTreeAndAttachments() async throws {
        let original = try await openFixture()
        let (_, reopened) = try await saveAndReopen(original)
        #expect(reopened.root == original.root)
        #expect(reopened.innerHeader.binaries == original.innerHeader.binaries)
        #expect(reopened.header.cipher == original.header.cipher)
        #expect(reopened.header.compression == original.header.compression)
        #expect(reopened.header.versionMinor == original.header.versionMinor)
    }

    @Test func keepsTheDatabasesOwnKDFSettings() async throws {
        let original = try await openFixture()
        let data = try await KDBX4Writer.serialize(original, key: CompositeKey(password: "test"))
        let header = try KDBX4Header(parsing: data)
        guard case let .argon2(variant, version, salt, iterations, memory, parallelism) = header.kdf,
              case let .argon2(variant0, version0, salt0, iterations0, memory0, parallelism0) = original.header.kdf
        else { Issue.record("expected Argon2"); return }
        #expect(variant == variant0 && version == version0)
        #expect(iterations == iterations0 && memory == memory0 && parallelism == parallelism0)
        #expect(salt != salt0)
        #expect(salt.count == 32)
        // The full open is covered with the fast KDF elsewhere; this checks the header only.
    }

    /// Decision 14: never save a payload the reader would refuse to reopen.
    @Test func payloadOverTheLimitIsRefused() async throws {
        let original = try await openFixture()
        await #expect(throws: KDBXError.payloadTooLarge) {
            _ = try await KDBX4Writer.serialize(original, key: CompositeKey(password: "test"),
                                                settings: .init(kdf: Self.fastArgon2, maxPayload: 1024))
        }
    }

    @Test func everySaveUsesFreshRandomness() async throws {
        let original = try await openFixture()
        let (first, a) = try await saveAndReopen(original)
        let (second, b) = try await saveAndReopen(original)
        #expect(first != second)
        #expect(a.header.masterSeed != b.header.masterSeed)
        #expect(a.header.encryptionIV != b.header.encryptionIV)
        #expect(a.innerHeader.streamKey != b.innerHeader.streamKey)
        #expect(a.header.masterSeed != original.header.masterSeed)
        #expect(a.root == b.root)
    }

    @Test func wrongPasswordCannotOpenTheSavedFile() async throws {
        let original = try await openFixture()
        let data = try await KDBX4Writer.serialize(original, key: CompositeKey(password: "test"),
                                                   settings: .init(kdf: Self.fastArgon2))
        await #expect(throws: KDBXError.wrongCredentials) {
            try await KDBX4Reader.open(data: data, key: CompositeKey(password: "nope"))
        }
    }

    @Test(arguments: [PayloadCipher.aes256CBC, .chaCha20], [PayloadCompression.gzip, .none])
    func cipherAndCompressionCombinations(cipher: PayloadCipher, compression: PayloadCompression) async throws {
        let original = try await openFixture()
        let settings = KDBX4Writer.Settings(cipher: cipher, compression: compression, kdf: Self.fastArgon2)
        let (_, reopened) = try await saveAndReopen(original, settings: settings)
        #expect(reopened.header.cipher == cipher)
        #expect(reopened.header.compression == compression)
        #expect(reopened.root == original.root)
    }

    @Test func aesKDFRoundTrips() async throws {
        let original = try await openFixture()
        let settings = KDBX4Writer.Settings(kdf: .aesKDF(seed: Array(repeating: 0, count: 32), rounds: 1_000))
        let (_, reopened) = try await saveAndReopen(original, settings: settings)
        guard case .aesKDF(_, let rounds) = reopened.header.kdf else { Issue.record("expected AES-KDF"); return }
        #expect(rounds == 1_000)
        #expect(reopened.root == original.root)
    }

    @Test func editedTreeIsWritten() async throws {
        var document = try await openFixture()
        document.root.children.append(KDBXNode(name: "LatchkeeTest", content: .text("hello")))
        let (_, reopened) = try await saveAndReopen(document)
        #expect(reopened.root.child(named: "LatchkeeTest")?.text == "hello")
    }

    @Test func headerFieldsSurviveSerialization() throws {
        let dict = KDBX4Writer.dictionary(for: Self.fastArgon2)
        let bytes = KDBX4Header.serializeFields(
            versionMinor: 1, cipher: .chaCha20, compression: .gzip, masterSeed: Array(repeating: 1, count: 32),
            encryptionIV: Array(repeating: 2, count: 12), kdfDictionary: dict,
            publicCustomData: VariantDictionary(entries: [.init(key: "x", value: .string("y"))]),
            unknownFields: [.init(id: 99, value: [1, 2, 3])])
        let header = try KDBX4Header(parsing: bytes + Array(SHA256.hash(data: bytes)) + Array(repeating: 0, count: 32))
        #expect(header.versionMinor == 1)
        #expect(header.cipher == .chaCha20)
        #expect(header.masterSeed == Array(repeating: 1, count: 32))
        #expect(header.kdfDictionary == dict)
        #expect(header.publicCustomData?["x"] == .string("y"))
        #expect(header.unknownFields == [.init(id: 99, value: [1, 2, 3])])
        #expect(header.headerBytes == bytes)
    }
}

/// Writes saved databases for checking with another client, e.g.
/// `LATCHKEE_INTEROP_DIR=/tmp/out swift test --filter Interop`, then
/// `keepassxc-cli ls /tmp/out/<file>.kdbx` with password `test`.
@Suite("Interop output", .enabled(if: ProcessInfo.processInfo.environment["LATCHKEE_INTEROP_DIR"] != nil))
struct InteropOutputTests {
    @Test func writeSamples() async throws {
        let directory = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LATCHKEE_INTEROP_DIR"]))
        let document = try await KDBX4WriterTests.fixture.value
        let samples: [(String, KDBX4Writer.Settings)] = [
            ("argon2-aes-gzip", .init(kdf: KDBX4WriterTests.fastArgon2)),
            ("argon2-chacha-plain", .init(cipher: .chaCha20, compression: PayloadCompression.none,
                                          kdf: KDBX4WriterTests.fastArgon2)),
            ("aeskdf-aes-gzip", .init(kdf: .aesKDF(seed: Array(repeating: 0, count: 32), rounds: 1_000))),
        ]
        for (name, settings) in samples {
            let data = try await KDBX4Writer.serialize(document, key: CompositeKey(password: "test"), settings: settings)
            try data.write(to: directory.appendingPathComponent("\(name).kdbx"))
        }
    }
}
