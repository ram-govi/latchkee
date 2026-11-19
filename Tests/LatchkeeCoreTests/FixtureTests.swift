import Foundation
import Testing

/// Confirms fixtures are bundled as test resources and are what the README says.
@Suite("Fixtures")
struct FixtureTests {
    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    @Test func kdbx31FixtureHasKDBX31Header() throws {
        let data = try Self.fixture("kdbx31-kxc-aeskdf.kdbx")
        #expect(Array(data.prefix(8)) == [0x03, 0xD9, 0xA2, 0x9A, 0x67, 0xFB, 0x4B, 0xB5])
        let minor = UInt16(data[8]) | UInt16(data[9]) << 8
        let major = UInt16(data[10]) | UInt16(data[11]) << 8
        #expect(major == 3 && minor == 1)
    }

    @Test func kdbx4FixtureHasKDBX40Header() throws {
        let data = try Self.fixture("kxc-argon2d-aes.kdbx")
        #expect(Array(data.prefix(8)) == [0x03, 0xD9, 0xA2, 0x9A, 0x67, 0xFB, 0x4B, 0xB5])
        let minor = UInt16(data[8]) | UInt16(data[9]) << 8
        let major = UInt16(data[10]) | UInt16(data[11]) << 8
        #expect(major == 4 && minor == 0)
    }

    @Test(arguments: [
        ("keyfile-binary32.key", 32),
        ("keyfile-hex64.key", 64),
        ("keyfile-arbitrary.bin", 100),
    ])
    func keyfileSizes(name: String, size: Int) throws {
        #expect(try Self.fixture(name).count == size)
    }

    @Test func xmlKeyfileIsVersion2() throws {
        let text = try #require(String(data: try Self.fixture("keyfile-xml.keyx"), encoding: .utf8))
        #expect(text.contains("<Version>2.0</Version>"))
        #expect(text.contains("<Data Hash="))
    }
}
