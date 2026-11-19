import Foundation
import Testing
@testable import LatchkeeCore

/// Times Argon2 with real-world KDBX parameters. Off by default; run with
/// `LATCHKEE_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter Argon2Benchmark`.
@Suite("Argon2 benchmark", .enabled(if: ProcessInfo.processInfo.environment["LATCHKEE_BENCH"] == "1"))
struct Argon2BenchmarkTests {
    /// Parameters of the owner's KeePassXC test database (Argon2d, 64 MiB, 80 iterations, 4 lanes).
    @Test func keepassxcDefaultArgon2d() throws {
        let clock = ContinuousClock()
        let elapsed = try clock.measure {
            _ = try Argon2Raw.hash(
                variant: .d, version: .v13,
                password: [UInt8](repeating: 7, count: 32), salt: [UInt8](repeating: 9, count: 32),
                iterations: 80, memoryKiB: 64 * 1024, parallelism: 4, length: 32
            )
        }
        print("Argon2d 64 MiB x 80 iterations x 4 lanes: \(elapsed)")
    }
}
