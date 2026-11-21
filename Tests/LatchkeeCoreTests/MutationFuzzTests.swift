import Foundation
@testable import LatchkeeCore
import Testing

/// Seeded SplitMix64, so every failing case can be replayed from its seed.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The valid input to each parsing stage of one fixture, decrypted once
/// (generalizes `RealFixture` to any catalog fixture and key). Key derivation
/// never runs on mutated input.
struct FixtureStages: Sendable {
    let file: [UInt8]
    let header: KDBX4Header
    let keys: PayloadKeys
    let compressed: [UInt8]
    let payload: [UInt8]
    let inner: InnerHeader

    static func load(_ fixture: FixtureCatalog.Fixture) async throws -> FixtureStages {
        let file = try [UInt8](fixture.data())
        let header = try KDBX4Header(parsing: file)
        let transformed = try await KeyDerivationFunction.derive(fixture.key().compositeHash(), parameters: header.kdf)
        let keys = PayloadKeys(masterSeed: header.masterSeed, transformedKey: transformed)
        let ciphertext = try KDBX4BlockStream.read(file, from: header.payloadOffset, keys: keys)
        let compressed = try CipherEngine.decrypt(ciphertext, cipher: header.cipher,
                                                  key: keys.encryptionKey, iv: header.encryptionIV)
        let payload = try ZlibCodec.decompressPayload(compressed, compression: header.compression)
        let inner = try InnerHeader(parsing: payload)
        return FixtureStages(file: file, header: header, keys: keys, compressed: compressed,
                             payload: payload, inner: inner)
    }
}

/// Fuzz-style tests for the parsers that read untrusted files (design item 49,
/// Goal 9). Each case must return or throw `KDBXError`; a trap kills the test
/// process, and the case being run is left in `.build/fuzz-current-case`.
///
/// Larger local runs: `LATCHKEE_FUZZ_ITERATIONS=200000 swift test --filter MutationFuzzTests`
@Suite("Mutation fuzzing", .serialized)
struct MutationFuzzTests {
    enum Stage: String, CaseIterable, Sendable {
        case header, blockStream, decompress, innerHeader, xml
    }

    static let iterations: Int = {
        ProcessInfo.processInfo.environment["LATCHKEE_FUZZ_ITERATIONS"].flatMap(Int.init) ?? 2_000
    }()

    static let currentCaseURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".build/fuzz-current-case")

    private static let stageCache = Task {
        var stages: [String: FixtureStages] = [:]
        for fixture in FixtureCatalog.presentOpening {
            stages[fixture.name] = try await FixtureStages.load(fixture)
        }
        return stages
    }

    private static func record(_ fixture: String, _ stage: Stage, seed: UInt64) {
        let text = "LATCHKEE_FUZZ_REPLAY=\"\(fixture) \(stage.rawValue) \(seed)\" swift test --filter replayOneCase\n"
        FileManager.default.createFile(atPath: currentCaseURL.path, contents: Data(text.utf8))
    }

    /// Bit flips, truncations, and length-field changes.
    static func mutate(_ input: [UInt8], using rng: inout SeededGenerator) -> [UInt8] {
        var bytes = input
        guard !bytes.isEmpty else { return [UInt8.random(in: 0...255, using: &rng)] }
        for _ in 0..<Int.random(in: 1...4, using: &rng) {
            switch Int.random(in: 0..<4, using: &rng) {
            case 0:
                let i = Int.random(in: 0..<bytes.count, using: &rng)
                bytes[i] ^= 1 << UInt8.random(in: 0..<8, using: &rng)
            case 1:
                bytes.removeLast(Int.random(in: 0..<bytes.count, using: &rng))
            case 2:
                guard bytes.count >= 4 else { continue }
                let i = Int.random(in: 0...(bytes.count - 4), using: &rng)
                let old = Int32(littleEndian: Array(bytes[i..<i + 4]))
                let candidates: [Int32] = [0, -1, 1, .max, .min, old &+ 1, old &- 1, Int32(bytes.count), old &* 2]
                let value = candidates.randomElement(using: &rng)!
                bytes.replaceSubrange(i..<i + 4, with: value.littleEndianBytes)
            default:
                let i = Int.random(in: 0..<bytes.count, using: &rng)
                bytes[i] = UInt8.random(in: 0...255, using: &rng)
            }
            if bytes.isEmpty { break }
        }
        return bytes
    }

    /// Runs one stage on mutated input. Every stage throws only `KDBXError`
    /// (typed throws), so reaching the end of this function is a pass.
    static func run(_ stage: Stage, _ s: FixtureStages, seed: UInt64) {
        var rng = SeededGenerator(seed: seed)
        switch stage {
        case .header:
            _ = try? KDBX4Header(parsing: mutate(s.file, using: &rng))
        case .blockStream:
            let payloadStart = s.header.payloadOffset
            let mutated = Array(s.file[..<payloadStart]) + mutate(Array(s.file[payloadStart...]), using: &rng)
            _ = try? KDBX4BlockStream.read(mutated, from: payloadStart, keys: s.keys)
        case .decompress:
            _ = try? ZlibCodec.decompressPayload(mutate(s.compressed, using: &rng), compression: s.header.compression)
        case .innerHeader:
            _ = try? InnerHeader(parsing: mutate(s.payload, using: &rng))
        case .xml:
            let xml = Array(s.payload[s.inner.xmlOffset...])
            _ = try? KDBX4XMLParser.parse(mutate(xml, using: &rng), from: 0, innerHeader: s.inner)
        }
    }

    /// Replays one case from `.build/fuzz-current-case`:
    /// `LATCHKEE_FUZZ_REPLAY="<fixture> <stage> <seed>" swift test --filter replayOneCase`
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LATCHKEE_FUZZ_REPLAY"] != nil))
    func replayOneCase() async throws {
        let parts = try #require(ProcessInfo.processInfo.environment["LATCHKEE_FUZZ_REPLAY"])
            .split(separator: " ").map(String.init)
        try #require(parts.count == 3)
        let stage = try #require(Stage(rawValue: parts[1]))
        let seed = try #require(UInt64(parts[2]))
        let stages = try #require(try await Self.stageCache.value[parts[0]])
        Self.run(stage, stages, seed: seed)
    }

    @Test(.enabled(if: !FixtureCatalog.presentOpening.isEmpty),
          arguments: FixtureCatalog.presentOpening, Stage.allCases)
    func mutatedInputNeverCrashes(_ fixture: FixtureCatalog.Fixture, _ stage: Stage) async throws {
        let stages = try #require(try await Self.stageCache.value[fixture.name])
        for iteration in 0..<Self.iterations {
            // Stable across runs: the stage's position, not `hashValue`, which is randomized.
            let stageIndex = UInt64(Stage.allCases.firstIndex(of: stage)!)
            let seed = UInt64(iteration) << 8 | stageIndex
            Self.record(fixture.name, stage, seed: seed)
            Self.run(stage, stages, seed: seed)
        }
        try? FileManager.default.removeItem(at: Self.currentCaseURL)
    }

    // MARK: Writer/parser round trip

    @Test func randomTreesRoundTripThroughWriterAndParser() throws {
        let inner = InnerHeader(streamCipher: .chaCha20,
                                streamKey: SecureBytes(copying: [UInt8](repeating: 0x5A, count: 64)),
                                binaries: [], unknownFields: [])
        for seed in UInt64(0)..<1_000 {
            var rng = SeededGenerator(seed: seed)
            var budget = 200
            let root = KDBXNode(name: "KeePassFile",
                                children: (0..<Int.random(in: 0...4, using: &rng)).map { _ in
                                    RandomTree.node(depth: 1, budget: &budget, using: &rng)
                                })
            let xml = try XMLTreeWriter.write(root, innerHeader: inner)
            let parsed = try KDBX4XMLParser.parse(xml, from: 0, innerHeader: inner)
            #expect(parsed == root, "seed \(seed)")
            if parsed != root { return }
        }
    }
}

/// Random trees inside the writer's contract (item 49): ASCII element names,
/// unique attributes in name order with `Protected` only on protected leaves
/// (where the parser keeps it), non-empty text on leaves
/// only from characters XML 1.0 allows, random protected bytes, depth under 256.
enum RandomTree {
    static let nameStart = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_")
    static let nameRest = nameStart + Array("0123456789-.")
    static let textPool: [Unicode.Scalar] = Array("abc XYZ 019 &<>\"' \t\n\r=;#".unicodeScalars)
        + ["\u{E9}", "\u{4E2D}", "\u{1F511}", "\u{D7FF}", "\u{E000}", "\u{FFFD}", "\u{10FFFF}", "\u{85}", "\u{A0}"]

    static func name(using rng: inout SeededGenerator) -> String {
        var s = String(nameStart.randomElement(using: &rng)!)
        for _ in 0..<Int.random(in: 0...8, using: &rng) { s.append(nameRest.randomElement(using: &rng)!) }
        return s == "Protected" ? "P" : s
    }

    static func text(using rng: inout SeededGenerator, allowEmpty: Bool) -> String {
        let count = Int.random(in: (allowEmpty ? 0 : 1)...24, using: &rng)
        var scalars = String.UnicodeScalarView()
        for _ in 0..<count { scalars.append(textPool.randomElement(using: &rng)!) }
        return String(scalars)
    }

    static func node(depth: Int, budget: inout Int, using rng: inout SeededGenerator) -> KDBXNode {
        budget -= 1
        var attributes: [String: String] = [:]
        for _ in 0..<Int.random(in: 0...3, using: &rng) {
            attributes[name(using: &rng)] = text(using: &rng, allowEmpty: true)
        }
        attributes["Protected"] = nil
        let sorted = attributes.map { KDBXNode.Attribute(name: $0.key, value: $0.value) }.sorted { $0.name < $1.name }

        // One in 50 trees has a deep chain, to cover nesting near the limit.
        let canNest = depth < 250 && budget > 0
        let kind = canNest ? Int.random(in: 0..<10, using: &rng) : Int.random(in: 0..<3, using: &rng)
        switch kind {
        case 0:
            return KDBXNode(name: name(using: &rng), attributes: sorted, content: .none)
        case 1:
            return KDBXNode(name: name(using: &rng), attributes: sorted,
                            content: .text(text(using: &rng, allowEmpty: false)))
        case 2:
            let bytes = (0..<Int.random(in: 1...40, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            // The parser keeps `Protected="True"` on protected nodes, so a parsed
            // tree always has it; add it here in name order, as the parser does.
            let marked = (sorted + [.init(name: "Protected", value: "True")]).sorted { $0.name < $1.name }
            return KDBXNode(name: name(using: &rng), attributes: marked, content: .protected(SecureBytes(copying: bytes)))
        case 3 where Int.random(in: 0..<50, using: &rng) == 0:
            var chain = KDBXNode(name: "Leaf", content: .text("deep"))
            for _ in 0..<(250 - depth) { chain = KDBXNode(name: "D", children: [chain]) }
            return KDBXNode(name: name(using: &rng), attributes: sorted, children: [chain])
        default:
            let children = (0..<Int.random(in: 1...4, using: &rng)).map { _ in
                node(depth: depth + 1, budget: &budget, using: &rng)
            }
            return KDBXNode(name: name(using: &rng), attributes: sorted, children: children)
        }
    }
}
