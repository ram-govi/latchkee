import Foundation
@testable import LatchkeeCore
import Testing

/// Every database fixture, with its key and what opening it should do
/// (design item 55). Fixtures that are not in `Fixtures/` yet are listed too;
/// tests skip them until the owner makes them (item 48, Question 6).
enum FixtureCatalog {
    enum Expected: Sendable {
        case opens
        case fails(KDBXError)
    }

    struct Fixture: Sendable, CustomTestStringConvertible {
        let name: String
        let password: String?
        let keyFile: String?
        let expected: Expected

        var testDescription: String { name }

        var url: URL? {
            Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)
        }

        var exists: Bool { url != nil }

        var opens: Bool {
            if case .opens = expected { true } else { false }
        }

        func data() throws -> Data {
            guard let url else { throw CocoaError(.fileNoSuchFile) }
            return try Data(contentsOf: url)
        }

        func key() throws -> CompositeKey {
            let keyData = try keyFile.map { name -> Data in
                guard let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                return try Data(contentsOf: url)
            }
            return try CompositeKey(password: password, keyFile: keyData)
        }

        func open() async throws -> KDBX4Document {
            try await KDBX4Reader.open(data: data(), key: key())
        }
    }

    private static func kdbx4(_ name: String, password: String? = "test", keyFile: String? = nil) -> Fixture {
        Fixture(name: name, password: password, keyFile: keyFile, expected: .opens)
    }

    static let all: [Fixture] = [
        Fixture(name: "kdbx31-kxc-aeskdf.kdbx", password: "test", keyFile: nil,
                expected: .fails(.unsupportedVersion(major: 3, minor: 1))),
        kdbx4("kxc-argon2d-aes.kdbx"),
        kdbx4("kxc-argon2d-aes-entries.kdbx"),
        kdbx4("kxc-argon2id-chacha20.kdbx"),
        kdbx4("kxc-aeskdf-kdbx4.kdbx"),
        kdbx4("kxc-uncompressed.kdbx"),
        kdbx4("kxc-keyfile-xml.kdbx", keyFile: "keyfile-xml.keyx"),
        kdbx4("kxc-keyfile-binary32-only.kdbx", password: nil, keyFile: "keyfile-binary32.key"),
        kdbx4("kxc-keyfile-hex64.kdbx", keyFile: "keyfile-hex64.key"),
        kdbx4("kxc-keyfile-arbitrary.kdbx", keyFile: "keyfile-arbitrary.bin"),
        Fixture(name: "kxc-twofish.kdbx", password: "test", keyFile: nil,
                expected: .fails(.unsupportedCipher(uuid: KDBXError.twofishUUID))),
        kdbx4("kp2-aeskdf-aes.kdbx"),
        kdbx4("strongbox-argon2id.kdbx"),
        kdbx4("keepassium-argon2id-chacha20.kdbx"),
    ]

    static let present = all.filter(\.exists)
    static let presentOpening = present.filter(\.opens)
    static let missing = all.filter { !$0.exists }

    /// Each opening fixture is decrypted once per test run; key derivation for
    /// the real clients' settings is slow in debug builds.
    private static let openTasks: [String: Task<KDBX4Document, any Error>] = Dictionary(
        uniqueKeysWithValues: presentOpening.map { fixture in (fixture.name, Task { try await fixture.open() }) })

    static func document(_ fixture: Fixture) async throws -> KDBX4Document {
        if let task = openTasks[fixture.name] { return try await task.value }
        return try await fixture.open()
    }

    static func named(_ name: String) -> Fixture? {
        all.first { $0.name == name }
    }

    /// The flags byte of each attachment in the pool, in pool order (bit 0 =
    /// protected). Recorded in `Fixtures/README.md`.
    static func attachmentFlags(_ name: String) async throws -> [UInt8] {
        guard let fixture = named(name) else { throw CocoaError(.fileNoSuchFile) }
        return try await document(fixture).innerHeader.binaries.map(\.flags)
    }
}
