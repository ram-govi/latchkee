import Foundation
import Security

public enum PasswordGeneratorError: Error, Equatable, Sendable {
    /// No character set is selected, or exclusions left none.
    case noCharacters
    case randomGenerationFailed
}

/// Random passwords (design item 27).
///
/// Every selected set contributes at least one character; the rest are drawn
/// from all selected sets together, then the result is shuffled. Each choice
/// uses rejection sampling over `SecRandomCopyBytes`, so every character is
/// equally likely. The password is built in `SecureBytes` and never held as a
/// `String`.
public struct PasswordGenerator: Sendable, Equatable {
    public struct CharacterSets: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let lowercase = CharacterSets(rawValue: 1 << 0)
        public static let uppercase = CharacterSets(rawValue: 1 << 1)
        public static let digits = CharacterSets(rawValue: 1 << 2)
        public static let symbols = CharacterSets(rawValue: 1 << 3)
        public static let all: CharacterSets = [.lowercase, .uppercase, .digits, .symbols]
    }

    public static let lengthRange = 8...128
    public static let defaultLength = 20

    /// Characters people confuse when reading or typing a password.
    static let lookAlikes = Set("Il1|O0o".utf8)

    /// Clamped to `lengthRange`.
    public var length: Int {
        didSet { length = min(max(length, Self.lengthRange.lowerBound), Self.lengthRange.upperBound) }
    }
    public var characterSets: CharacterSets
    public var excludeLookAlikes: Bool

    public init(length: Int = defaultLength, characterSets: CharacterSets = .all, excludeLookAlikes: Bool = false) {
        self.length = min(max(length, Self.lengthRange.lowerBound), Self.lengthRange.upperBound)
        self.characterSets = characterSets
        self.excludeLookAlikes = excludeLookAlikes
    }

    /// The characters of each selected set, after exclusions; empty sets dropped.
    var groups: [[UInt8]] {
        let all: [(CharacterSets, String)] = [
            (.lowercase, "abcdefghijklmnopqrstuvwxyz"),
            (.uppercase, "ABCDEFGHIJKLMNOPQRSTUVWXYZ"),
            (.digits, "0123456789"),
            (.symbols, ##"!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~"##),
        ]
        return all.compactMap { set, characters in
            guard characterSets.contains(set) else { return nil }
            let bytes = characters.utf8.filter { !excludeLookAlikes || !Self.lookAlikes.contains($0) }
            return bytes.isEmpty ? nil : Array(bytes)
        }
    }

    /// Strength estimate: `length × log2(alphabet size)`. Slightly high, since the
    /// one-per-set rule removes a few combinations.
    public var entropyBits: Double {
        let size = groups.reduce(0) { $0 + $1.count }
        return size > 1 ? Double(length) * log2(Double(size)) : 0
    }

    public func generate() throws(PasswordGeneratorError) -> SecureBytes {
        var random = SystemRandom()
        return try generate(using: &random)
    }

    func generate(using random: inout some RandomSource) throws(PasswordGeneratorError) -> SecureBytes {
        let groups = groups
        guard !groups.isEmpty else { throw .noCharacters }
        let alphabet = groups.flatMap { $0 }
        let output = SecureBytes(count: length)
        try output.withUnsafeMutableBytes { (buffer) throws(PasswordGeneratorError) in
            for (i, group) in groups.enumerated() {
                buffer[i] = group[try random.index(below: group.count)]
            }
            for i in groups.count..<buffer.count {
                buffer[i] = alphabet[try random.index(below: alphabet.count)]
            }
            // Fisher–Yates, so the guaranteed characters can be anywhere.
            for i in stride(from: buffer.count - 1, to: 0, by: -1) {
                buffer.swapAt(i, try random.index(below: i + 1))
            }
        }
        return output
    }
}

/// A source of uniform random indices.
protocol RandomSource {
    mutating func next() throws(PasswordGeneratorError) -> UInt32
}

extension RandomSource {
    /// Uniform in `0..<bound` by rejection sampling: values in the incomplete top
    /// range (where `% bound` would favour small results) are drawn again.
    mutating func index(below bound: Int) throws(PasswordGeneratorError) -> Int {
        precondition(bound > 0 && bound <= Int(UInt32.max))
        let bound = UInt32(bound)
        let limit = UInt32.max - (UInt32.max % bound + 1) % bound  // largest accepted value
        while true {
            let value = try next()
            if value <= limit { return Int(value % bound) }
        }
    }
}

/// `SecRandomCopyBytes`, read in blocks; the block is wiped as it's used and
/// when the generator finishes.
struct SystemRandom: RandomSource {
    private var block = [UInt32](repeating: 0, count: 64)
    private var position = 64

    mutating func next() throws(PasswordGeneratorError) -> UInt32 {
        if position == block.count {
            let status = block.withUnsafeMutableBytes {
                SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!)
            }
            guard status == errSecSuccess else { throw .randomGenerationFailed }
            position = 0
        }
        defer {
            block[position] = 0
            position += 1
        }
        return block[position]
    }
}
