import CryptoKit

/// KDBX 4 HMAC block stream (design item 17).
///
/// The encrypted payload after the header is split into blocks:
/// `HMAC (32 bytes) ‖ length (Int32 LE) ‖ ciphertext (length bytes)`.
/// Each block's HMAC-SHA256 covers `UInt64 LE index ‖ length ‖ ciphertext`, keyed with
/// that block's key, so blocks cannot be altered, reordered, dropped, or truncated
/// without detection. A block with length 0 ends the stream; its HMAC is checked too.
enum KDBX4BlockStream {
    static let defaultBlockSize = 1024 * 1024

    /// Verifies every block and returns the concatenated ciphertext.
    ///
    /// Nothing is returned unless every block, including the terminating one,
    /// verifies, so later stages never decrypt unauthenticated data.
    static func read(_ bytes: [UInt8], from offset: Int, keys: PayloadKeys) throws(KDBXError) -> [UInt8] {
        var position = offset
        var index: UInt64 = 0
        var ciphertext: [UInt8] = []
        ciphertext.reserveCapacity(max(0, bytes.count - offset))

        while true {
            guard bytes.count - position >= 36 else {
                throw .corruptPayload("block \(index) is truncated")
            }
            let storedHMAC = Array(bytes[position..<position + 32])
            let lengthBytes = Array(bytes[position + 32..<position + 36])
            let length = Int32(littleEndian: lengthBytes)
            guard length >= 0 else {
                throw .corruptPayload("block \(index) has negative length")
            }
            let dataStart = position + 36
            guard bytes.count - dataStart >= Int(length) else {
                throw .corruptPayload("block \(index) is truncated")
            }
            let data = bytes[dataStart..<dataStart + Int(length)]

            guard HMAC<SHA256>.isValidAuthenticationCode(
                storedHMAC, authenticating: index.littleEndianBytes + lengthBytes + data,
                using: keys.blockHMACKey(index: index))
            else {
                throw .blockHMACMismatch(index: index)
            }

            position = dataStart + Int(length)
            if length == 0 { break }
            ciphertext += data
            guard index < UInt64.max - 1 else { throw .corruptPayload("too many blocks") }
            index += 1
        }

        guard position == bytes.count else {
            throw .corruptPayload("\(bytes.count - position) unexpected bytes after the last block")
        }
        return ciphertext
    }

    /// Splits ciphertext into HMAC blocks and appends the terminating empty block.
    /// Used by the Phase 3 writer and by tests.
    static func write(_ ciphertext: [UInt8], keys: PayloadKeys, blockSize: Int = defaultBlockSize) -> [UInt8] {
        precondition(blockSize > 0 && blockSize <= Int(Int32.max))
        var out: [UInt8] = []
        out.reserveCapacity(ciphertext.count + (ciphertext.count / blockSize + 2) * 36)
        var index: UInt64 = 0
        var start = 0
        while true {
            let end = min(start + blockSize, ciphertext.count)
            let data = ciphertext[start..<end]
            let lengthBytes = Int32(data.count).littleEndianBytes
            let mac = HMAC<SHA256>.authenticationCode(
                for: index.littleEndianBytes + lengthBytes + data,
                using: keys.blockHMACKey(index: index))
            out += Array(mac) + lengthBytes + data
            if data.isEmpty { break }
            start = end
            index += 1
        }
        return out
    }
}
