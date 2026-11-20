/// Bounds-checked little-endian reader. Every read past the end throws, so malformed
/// input cannot crash the parser.
struct ByteReader {
    let bytes: [UInt8]
    private(set) var offset: Int
    /// Builds the error for a truncated read (header vs. payload context).
    private let truncated: (String) -> KDBXError

    init(_ bytes: [UInt8], offset: Int = 0, truncated: @escaping (String) -> KDBXError = { .corruptHeader("truncated \($0)") }) {
        self.bytes = bytes
        self.offset = offset
        self.truncated = truncated
    }

    var remaining: Int { bytes.count - offset }

    mutating func read(_ count: Int, _ what: @autoclosure () -> String) throws(KDBXError) -> [UInt8] {
        guard count >= 0, count <= remaining else {
            throw truncated(what())
        }
        defer { offset += count }
        return Array(bytes[offset..<offset + count])
    }

    /// Reads `count` bytes straight into a `SecureBytes`, with no intermediate array.
    mutating func readSecure(_ count: Int, _ what: @autoclosure () -> String) throws(KDBXError) -> SecureBytes {
        guard count >= 0, count <= remaining else {
            throw truncated(what())
        }
        defer { offset += count }
        let start = offset
        return SecureBytes(count: count) { (out: UnsafeMutableRawBufferPointer) in
            bytes.withUnsafeBytes { source in
                out.copyMemory(from: UnsafeRawBufferPointer(rebasing: source[start..<start + count]))
            }
        }
    }

    mutating func readUInt8(_ what: @autoclosure () -> String) throws(KDBXError) -> UInt8 {
        try read(1, what())[0]
    }

    mutating func readUInt16(_ what: @autoclosure () -> String) throws(KDBXError) -> UInt16 {
        UInt16(littleEndian: try read(2, what()))
    }

    mutating func readUInt32(_ what: @autoclosure () -> String) throws(KDBXError) -> UInt32 {
        UInt32(littleEndian: try read(4, what()))
    }

    mutating func readInt32(_ what: @autoclosure () -> String) throws(KDBXError) -> Int32 {
        Int32(bitPattern: try readUInt32(what()))
    }
}

extension FixedWidthInteger {
    init(littleEndian bytes: [UInt8]) {
        var value: Self = 0
        for (i, byte) in bytes.enumerated() {
            value |= Self(truncatingIfNeeded: byte) << (8 * i)
        }
        self = value
    }

    var littleEndianBytes: [UInt8] {
        (0..<(Self.bitWidth / 8)).map { UInt8(truncatingIfNeeded: self >> (8 * $0)) }
    }
}
