/// ChaCha20 stream cipher, RFC 7539 (256-bit key, 96-bit nonce, 32-bit block counter).
///
/// Used for the KDBX 4 payload (counter starts at 0) and, later, the inner
/// protected-value stream, which consumes keystream across many calls; `apply`
/// therefore keeps its position between calls. `wipe()` zeroes the key state.
struct ChaCha20 {
    private var state: [UInt32]
    private var keystream = [UInt8](repeating: 0, count: 64)
    private var used = 64
    private var exhausted = false

    init(key: [UInt8], nonce: [UInt8], counter: UInt32 = 0) {
        precondition(key.count == 32, "ChaCha20 key must be 32 bytes")
        precondition(nonce.count == 12, "ChaCha20 nonce must be 12 bytes")
        func word(_ bytes: [UInt8], _ i: Int) -> UInt32 {
            UInt32(littleEndian: Array(bytes[(4 * i)..<(4 * i + 4)]))
        }
        state = [0x6170_7865, 0x3320_646E, 0x7962_2D32, 0x6B20_6574]
        state += (0..<8).map { word(key, $0) }
        state.append(counter)
        state += (0..<3).map { word(nonce, $0) }
    }

    /// XORs `bytes` with the next keystream bytes. Throws once the 32-bit block
    /// counter would wrap (256 GiB of keystream), which no valid database reaches.
    mutating func apply(_ bytes: inout [UInt8]) throws(KDBXError) {
        for i in bytes.indices {
            if used == 64 { try refill() }
            bytes[i] ^= keystream[used]
            used += 1
        }
    }

    /// Zeroes the key state and the buffered keystream. The cipher cannot be used
    /// afterwards.
    mutating func wipe() {
        for i in state.indices { state[i] = 0 }
        for i in keystream.indices { keystream[i] = 0 }
        used = 64
        exhausted = true
    }

    private mutating func refill() throws(KDBXError) {
        guard !exhausted else { throw .corruptPayload("ChaCha20 keystream exhausted") }
        var x = state
        defer { for i in x.indices { x[i] = 0 } }
        @inline(__always) func quarter(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
            x[a] &+= x[b]; x[d] ^= x[a]; x[d] = x[d].rotatedLeft(16)
            x[c] &+= x[d]; x[b] ^= x[c]; x[b] = x[b].rotatedLeft(12)
            x[a] &+= x[b]; x[d] ^= x[a]; x[d] = x[d].rotatedLeft(8)
            x[c] &+= x[d]; x[b] ^= x[c]; x[b] = x[b].rotatedLeft(7)
        }
        for _ in 0..<10 {
            quarter(0, 4, 8, 12); quarter(1, 5, 9, 13); quarter(2, 6, 10, 14); quarter(3, 7, 11, 15)
            quarter(0, 5, 10, 15); quarter(1, 6, 11, 12); quarter(2, 7, 8, 13); quarter(3, 4, 9, 14)
        }
        for i in 0..<16 {
            let word = x[i] &+ state[i]
            keystream[4 * i] = UInt8(truncatingIfNeeded: word)
            keystream[4 * i + 1] = UInt8(truncatingIfNeeded: word >> 8)
            keystream[4 * i + 2] = UInt8(truncatingIfNeeded: word >> 16)
            keystream[4 * i + 3] = UInt8(truncatingIfNeeded: word >> 24)
        }
        used = 0
        if state[12] == .max { exhausted = true } else { state[12] += 1 }
    }
}

extension UInt32 {
    @inline(__always) func rotatedLeft(_ n: UInt32) -> UInt32 { (self << n) | (self >> (32 - n)) }
}
