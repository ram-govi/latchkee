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
    public struct Binary: Equatable, Sendable {
        public var flags: UInt8
        public var data: [UInt8]
        public var isProtected: Bool { flags & 0x01 != 0 }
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

            // The stream key goes straight into SecureBytes; nothing else is secret
            // until step 4 flags protected attachments.
            if id == FieldID.streamKey.rawValue {
                guard key == nil else { throw .corruptPayload("inner header: duplicate stream key") }
                guard length > 0 else { throw .corruptPayload("inner header: empty stream key") }
                key = try reader.readSecure(Int(length), "field \(id)")
                continue
            }
            let value = try reader.read(Int(length), "field \(id)")

            switch FieldID(rawValue: id) {
            case .end, .streamKey:
                break
            case .streamID:
                guard cipherID == nil else { throw .corruptPayload("inner header: duplicate stream cipher") }
                guard value.count == 4 else { throw .corruptPayload("inner header: stream cipher id length \(value.count)") }
                cipherID = UInt32(littleEndian: value)
            case .binary:
                guard let flags = value.first else { throw .corruptPayload("inner header: binary without flags") }
                binaries.append(Binary(flags: flags, data: Array(value.dropFirst())))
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
        for binary in binaries { field(FieldID.binary.rawValue, [binary.flags] + binary.data) }
        for extra in unknownFields { field(extra.id, extra.value) }
        field(FieldID.end.rawValue, [])
        return out
    }
}
