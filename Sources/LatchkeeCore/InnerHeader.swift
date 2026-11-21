/// Cipher for protected values inside the XML (inner header field 0x01).
public enum InnerStreamCipher: UInt32, Equatable, Sendable {
    case salsa20 = 2
    case chaCha20 = 3
}

/// KDBX 4 inner header (design item 21, Decision 3).
///
/// The decompressed payload starts with TLV fields (1-byte id, Int32 LE length,
/// value) and then the XML document:
/// - `0x01` inner stream cipher id (UInt32)
/// - `0x02` inner stream key
/// - `0x03` binary attachment: 1 flags byte (bit 0 = protected) + data, repeated,
///   in the order XML `<Value Ref="n"/>` indexes them
/// - `0x00` end of header
///
/// Unknown fields are kept in order so they can be written back.
public struct InnerHeader: Equatable, Sendable {
    /// One attachment in the pool (Decision 14, Question 4). Items with the
    /// protection flag (bit 0) are held in `SecureBytes` and wiped when the last
    /// document holding them is released (on lock); other items are ordinary
    /// arrays, released on lock.
    public struct Binary: Equatable, Sendable {
        public enum Content: Equatable, Sendable {
            case protected(SecureBytes)
            case plain([UInt8])
        }

        public var flags: UInt8
        public var content: Content

        public init(flags: UInt8, content: Content) {
            self.flags = flags
            self.content = content
        }

        /// A pool item as read from a file: in `SecureBytes` when flagged.
        public init(flags: UInt8, bytes: [UInt8]) {
            self.flags = flags
            var copy = bytes
            content = flags & 0x01 != 0 ? .protected(SecureBytes(consuming: &copy)) : .plain(bytes)
        }

        public var isProtected: Bool { flags & 0x01 != 0 }

        public var size: Int {
            switch content {
            case .protected(let secret): secret.count
            case .plain(let bytes): bytes.count
            }
        }

        /// Calls `body` with the bytes, wherever they are held.
        public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
            switch content {
            case .protected(let secret): try secret.withUnsafeBytes { try body($0) }
            case .plain(let bytes): try bytes.withUnsafeBytes(body)
            }
        }

        /// True when both items hold the same bytes (constant time for equal
        /// sizes), whatever their flags.
        public func hasSameBytes(as other: Binary) -> Bool {
            guard size == other.size else { return false }
            return withUnsafeBytes { a in
                other.withUnsafeBytes { b in
                    var diff: UInt8 = 0
                    for i in 0..<a.count { diff |= a[i] ^ b[i] }
                    return diff == 0
                }
            }
        }
    }

    public struct Field: Equatable, Sendable {
        public let id: UInt8
        public let value: [UInt8]
    }

    public var streamCipher: InnerStreamCipher
    /// Key for the inner stream cipher. It decrypts every protected value, so it is
    /// held in `SecureBytes` and wiped when the last copy is released.
    public var streamKey: SecureBytes
    /// Attachment pool, in file order.
    public var binaries: [Binary]
    public var unknownFields: [Field]
    /// Offset in the decompressed payload where the XML document starts.
    public let xmlOffset: Int

    enum FieldID: UInt8 {
        case end = 0
        case streamID = 1
        case streamKey = 2
        case binary = 3
    }

    init(streamCipher: InnerStreamCipher, streamKey: SecureBytes, binaries: [Binary],
         unknownFields: [Field], xmlOffset: Int = 0) {
        self.streamCipher = streamCipher
        self.streamKey = streamKey
        self.binaries = binaries
        self.unknownFields = unknownFields
        self.xmlOffset = xmlOffset
    }

    public init(parsing payload: [UInt8]) throws(KDBXError) {
        var reader = ByteReader(payload, truncated: { .corruptPayload("inner header: truncated \($0)") })
        var cipherID: UInt32?
        var key: SecureBytes?
        var binaries: [Binary] = []
        var unknown: [Field] = []

        while true {
            let id = try reader.readUInt8("field id")
            let length = try reader.readInt32("field \(id) length")
            guard length >= 0 else { throw .corruptPayload("inner header: field \(id) has negative length") }

            // The stream key and flagged attachments go straight into
            // SecureBytes, with no intermediate array.
            if id == FieldID.streamKey.rawValue {
                guard key == nil else { throw .corruptPayload("inner header: duplicate stream key") }
                guard length > 0 else { throw .corruptPayload("inner header: empty stream key") }
                key = try reader.readSecure(Int(length), "field \(id)")
                continue
            }
            if id == FieldID.binary.rawValue {
                guard length > 0 else { throw .corruptPayload("inner header: binary without flags") }
                let flags = try reader.readUInt8("field \(id) flags")
                let count = Int(length) - 1
                if flags & 0x01 != 0 {
                    binaries.append(Binary(flags: flags, content: .protected(try reader.readSecure(count, "field \(id)"))))
                } else {
                    binaries.append(Binary(flags: flags, content: .plain(try reader.read(count, "field \(id)"))))
                }
                continue
            }
            let value = try reader.read(Int(length), "field \(id)")

            switch FieldID(rawValue: id) {
            case .end, .streamKey, .binary:
                break
            case .streamID:
                guard cipherID == nil else { throw .corruptPayload("inner header: duplicate stream cipher") }
                guard value.count == 4 else { throw .corruptPayload("inner header: stream cipher id length \(value.count)") }
                cipherID = UInt32(littleEndian: value)
            case nil:
                unknown.append(Field(id: id, value: value))
            }
            if id == FieldID.end.rawValue { break }
        }

        guard let cipherID else { throw .corruptPayload("inner header: missing stream cipher") }
        guard let cipher = InnerStreamCipher(rawValue: cipherID) else {
            throw .corruptPayload("inner header: unsupported stream cipher \(cipherID)")
        }
        guard let key else { throw .corruptPayload("inner header: missing stream key") }

        streamCipher = cipher
        streamKey = key
        self.binaries = binaries
        unknownFields = unknown
        xmlOffset = reader.offset
    }

    /// Appends a protected item and returns its index (Decision 13). It never
    /// reuses an existing item with the same bytes, because that item may lack
    /// the protection flag; compaction on save merges duplicates.
    public mutating func addProtectedBinary(_ bytes: SecureBytes) -> Int {
        binaries.append(Binary(flags: 0x01, content: .protected(bytes)))
        return binaries.count - 1
    }

    /// Writes the inner header (without the XML). Field order follows KeePass:
    /// cipher, key, binaries, unknown fields, end.
    public func serialize() -> [UInt8] {
        var out: [UInt8] = []
        func field(_ id: UInt8, _ value: [UInt8]) {
            out += [id] + Int32(value.count).littleEndianBytes + value
        }
        field(FieldID.streamID.rawValue, streamCipher.rawValue.littleEndianBytes)
        // Written in place so the key is not copied into a temporary array.
        out += [FieldID.streamKey.rawValue] + Int32(streamKey.count).littleEndianBytes
        streamKey.withUnsafeBytes { out.append(contentsOf: $0) }
        for binary in binaries {
            // Written in place, so protected bytes are not copied into a temporary array.
            out += [FieldID.binary.rawValue] + Int32(binary.size + 1).littleEndianBytes + [binary.flags]
            binary.withUnsafeBytes { out.append(contentsOf: $0) }
        }
        for extra in unknownFields { field(extra.id, extra.value) }
        field(FieldID.end.rawValue, [])
        return out
    }
}
