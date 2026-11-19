import Testing
@testable import LatchkeeCore

/// Vectors from the reference implementation's `kats/` files (same as RFC 9106 §5)
/// and `src/test.c` of phc-winner-argon2 20190702.
@Suite("Argon2 reference vectors")
struct Argon2RawTests {
    static let password = [UInt8](repeating: 0x01, count: 32)
    static let salt = [UInt8](repeating: 0x02, count: 16)
    static let secret = [UInt8](repeating: 0x03, count: 8)
    static let ad = [UInt8](repeating: 0x04, count: 12)

    static func kat(_ variant: Argon2Variant, _ version: Argon2Version) throws -> [UInt8] {
        try Argon2Raw.hash(
            variant: variant, version: version,
            password: password, salt: salt, secret: secret, associatedData: ad,
            iterations: 3, memoryKiB: 32, parallelism: 4, length: 32
        )
    }

    @Test func argon2dVersion13() throws {
        #expect(try Self.kat(.d, .v13) == hex("512b391b6f1162975371d30919734294f868e3be3984f3c1a13a4db9fabe4acb"))
    }

    @Test func argon2dVersion10() throws {
        #expect(try Self.kat(.d, .v10) == hex("96a9d4e5a1734092c85e29f410a45914a5dd1f5cbf08b2670da68a0285abf32b"))
    }

    @Test func argon2idVersion13() throws {
        #expect(try Self.kat(.id, .v13) == hex("0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659"))
    }

    @Test func argon2idPasswordSomesalt() throws {
        let tag = try Argon2Raw.hash(
            variant: .id, version: .v13,
            password: Array("password".utf8), salt: Array("somesalt".utf8),
            iterations: 2, memoryKiB: 1 << 8, parallelism: 1, length: 32
        )
        #expect(tag == hex("9dfeb910e80bad0311fee20f9c0e2b12c17987b4cac90c2ef54d5b3021c68bfe"))
    }

    @Test func rejectsTooShortSalt() {
        #expect(throws: Argon2Error.self) {
            try Argon2Raw.hash(
                variant: .id, version: .v13,
                password: [1], salt: [1, 2, 3],
                iterations: 1, memoryKiB: 8, parallelism: 1, length: 32
            )
        }
    }
}

func hex(_ string: String) -> [UInt8] {
    var bytes: [UInt8] = []
    var index = string.startIndex
    while index < string.endIndex {
        let next = string.index(index, offsetBy: 2)
        bytes.append(UInt8(string[index..<next], radix: 16)!)
        index = next
    }
    return bytes
}
