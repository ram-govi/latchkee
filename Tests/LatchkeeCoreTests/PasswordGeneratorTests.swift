import Foundation
import Testing
@testable import LatchkeeCore

/// Replays fixed values, for checking rejection sampling.
struct ScriptedRandom: RandomSource {
    var values: [UInt32]
    var drawn = 0

    mutating func next() throws(PasswordGeneratorError) -> UInt32 {
        defer { drawn += 1 }
        return values[drawn % values.count]
    }
}

@Suite("Password generator")
struct PasswordGeneratorTests {
    static func text(_ secret: SecureBytes) -> String { String(decoding: secret.unsafeCopy(), as: UTF8.self) }

    @Test func defaultsAndLengthClamp() throws {
        #expect(try PasswordGenerator().generate().count == 20)
        #expect(PasswordGenerator(length: 3).length == 8)
        #expect(PasswordGenerator(length: 500).length == 128)
        var generator = PasswordGenerator()
        generator.length = 1_000
        #expect(generator.length == 128)
        #expect(try generator.generate().count == 128)
    }

    @Test(arguments: [
        PasswordGenerator.CharacterSets.lowercase, .uppercase, .digits, .symbols, [.lowercase, .digits], .all,
    ])
    func onlySelectedSetsAndEachAtLeastOnce(sets: PasswordGenerator.CharacterSets) throws {
        let generator = PasswordGenerator(length: 8, characterSets: sets)
        let allowed = Set(generator.groups.joined())
        for _ in 0..<200 {
            let bytes = try generator.generate().unsafeCopy()
            #expect(bytes.allSatisfy(allowed.contains))
            for group in generator.groups {
                #expect(bytes.contains(where: Set(group).contains))
            }
        }
    }

    @Test func excludesLookAlikes() throws {
        let generator = PasswordGenerator(length: 128, excludeLookAlikes: true)
        for _ in 0..<50 {
            let bytes = try generator.generate().unsafeCopy()
            #expect(!bytes.contains(where: PasswordGenerator.lookAlikes.contains))
        }
        #expect(generator.groups.map(\.count) == [24, 24, 8, 31])
    }

    @Test func noSetsThrows() {
        #expect(throws: PasswordGeneratorError.noCharacters) {
            try PasswordGenerator(characterSets: []).generate()
        }
    }

    @Test func entropy() {
        #expect(abs(PasswordGenerator(length: 20).entropyBits - 20 * log2(94)) < 0.001)
        #expect(abs(PasswordGenerator(length: 10, characterSets: .digits).entropyBits - 10 * log2(10)) < 0.001)
        #expect(PasswordGenerator(characterSets: []).entropyBits == 0)
    }

    @Test func rejectionSamplingRedrawsTopRange() throws {
        // For bound 10, 2^32 % 10 == 6, so the top six values must be rejected.
        let limit = UInt32.max - 6
        var random = ScriptedRandom(values: [UInt32.max, limit + 1, limit, 7])
        #expect(try random.index(below: 10) == Int(limit % 10))
        #expect(random.drawn == 3)
        #expect(try random.index(below: 10) == 7)

        // A power-of-two bound rejects nothing.
        var all = ScriptedRandom(values: [UInt32.max])
        #expect(try all.index(below: 64) == 63)
        #expect(all.drawn == 1)
    }

    @Test func charactersAreEvenlyDistributed() throws {
        // 2,000 × 128 digits: each digit expected 25,600 times. A chi-square
        // statistic above 27.88 (9 degrees of freedom, p = 0.001) flags bias.
        let generator = PasswordGenerator(length: 128, characterSets: .digits)
        var counts = [Int](repeating: 0, count: 10)
        for _ in 0..<2_000 {
            for byte in try generator.generate().unsafeCopy() { counts[Int(byte - UInt8(ascii: "0"))] += 1 }
        }
        let expected = Double(2_000 * 128) / 10
        let chiSquare = counts.reduce(0) { $0 + pow(Double($1) - expected, 2) / expected }
        #expect(chiSquare < 27.88, "counts: \(counts)")
    }

    @Test func passwordsDiffer() throws {
        let generator = PasswordGenerator()
        let passwords = try (0..<100).map { _ in Self.text(try generator.generate()) }
        #expect(Set(passwords).count == 100)
    }
}
