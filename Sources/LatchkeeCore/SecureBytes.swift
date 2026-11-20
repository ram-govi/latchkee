import Darwin

/// Owned buffer for secret bytes that is wiped with `memset_s` when released
/// (design item 9).
///
/// Each buffer is allocated separately and is not `mlock`ed (the locked arena of
/// design item 10 was dropped). Instances are immutable after creation apart from
/// `wipe()`; `init(count:fill:)` writes the contents once, before the instance is
/// shared.
public final class SecureBytes: @unchecked Sendable {
    private let pointer: UnsafeMutableRawPointer?
    public let count: Int

    public init(count: Int) {
        precondition(count >= 0)
        self.count = count
        pointer = count > 0 ? UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 16) : nil
        pointer?.initializeMemory(as: UInt8.self, repeating: 0, count: count)
    }

    /// Allocates `count` bytes and lets `fill` write them once, so a secret can be
    /// produced in place (for example by `SecRandomCopyBytes`) without a copy.
    /// If `fill` throws, the buffer is wiped and released.
    public convenience init<E: Error>(count: Int, fill: (UnsafeMutableRawBufferPointer) throws(E) -> Void) throws(E) {
        self.init(count: count)
        try withUnsafeMutableBytes(fill)
    }

    /// Copies `bytes`. The caller remains responsible for wiping its own copy.
    public convenience init(copying bytes: some Collection<UInt8>) {
        self.init(count: bytes.count)
        if let pointer {
            UnsafeMutableRawBufferPointer(start: pointer, count: count).copyBytes(from: bytes)
        }
    }

    /// Takes ownership of `bytes` and zeroes the source array.
    public convenience init(consuming bytes: inout [UInt8]) {
        self.init(copying: bytes)
        for i in bytes.indices { bytes[i] = 0 }
    }

    deinit {
        wipe()
        pointer?.deallocate()
    }

    public func withUnsafeBytes<R, E: Error>(_ body: (UnsafeRawBufferPointer) throws(E) -> R) throws(E) -> R {
        try body(UnsafeRawBufferPointer(start: pointer, count: count))
    }

    /// Writes into the buffer, so secrets can be built in place without a copy.
    func withUnsafeMutableBytes<R, E: Error>(_ body: (UnsafeMutableRawBufferPointer) throws(E) -> R) throws(E) -> R {
        try body(UnsafeMutableRawBufferPointer(start: pointer, count: count))
    }

    /// Zeroes the contents. `memset_s` is not removed by the optimizer.
    public func wipe() {
        guard let pointer, count > 0 else { return }
        _ = memset_s(pointer, count, 0, count)
    }

    /// Copies the bytes out. Use only at the point of display or export.
    public func unsafeCopy() -> [UInt8] {
        withUnsafeBytes { Array($0) }
    }
}

extension SecureBytes: Equatable {
    public static func == (lhs: SecureBytes, rhs: SecureBytes) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return lhs.withUnsafeBytes { a in
            rhs.withUnsafeBytes { b in
                var diff: UInt8 = 0
                for i in 0..<a.count { diff |= a[i] ^ b[i] }
                return diff == 0
            }
        }
    }
}
