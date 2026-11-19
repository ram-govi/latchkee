import Foundation

/// KDBX 4 VariantDictionary (KDF parameters and public custom data).
///
/// Entries keep their original order and unknown value types are kept as raw bytes,
/// so `serialize()` reproduces the input exactly (design item 13, Goal 8).
public struct VariantDictionary: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        case uint32(UInt32)
        case uint64(UInt64)
        case bool(Bool)
        case int32(Int32)
        case int64(Int64)
        case string(String)
        case bytes([UInt8])
        case unknown(type: UInt8, raw: [UInt8])
    }

    public struct Entry: Equatable, Sendable {
        public var key: String
        public var value: Value
    }

    static let version: UInt16 = 0x0100

    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public subscript(key: String) -> Value? {
        entries.first { $0.key == key }?.value
    }

    /// Replaces the value for `key` in place, or appends it, keeping entry order.
    public mutating func set(_ key: String, _ value: Value) {
        if let i = entries.firstIndex(where: { $0.key == key }) {
            entries[i].value = value
        } else {
            entries.append(Entry(key: key, value: value))
        }
    }

    init(parsing bytes: [UInt8]) throws(KDBXError) {
        var reader = ByteReader(bytes)
        let version = try reader.readUInt16("VariantDictionary version")
        // Only the major byte must match; a higher minor byte is still readable.
        guard version & 0xFF00 == Self.version & 0xFF00 else {
            throw .corruptHeader("VariantDictionary version \(version)")
        }
        var entries: [Entry] = []
        while true {
            let type = try reader.readUInt8("VariantDictionary entry type")
            if type == 0 { break }
            let keyLength = try reader.readInt32("VariantDictionary key length")
            let keyBytes = try reader.read(Int(keyLength), "VariantDictionary key")
            guard let key = String(bytes: keyBytes, encoding: .utf8) else {
                throw .corruptHeader("VariantDictionary key is not UTF-8")
            }
            let valueLength = try reader.readInt32("VariantDictionary value length")
            let raw = try reader.read(Int(valueLength), "VariantDictionary value for \(key)")
            entries.append(Entry(key: key, value: try Self.decode(type: type, raw: raw, key: key)))
        }
        self.entries = entries
    }

    private static func decode(type: UInt8, raw: [UInt8], key: String) throws(KDBXError) -> Value {
        func expect(_ count: Int) throws(KDBXError) {
            guard raw.count == count else {
                throw .corruptHeader("VariantDictionary value \(key) has \(raw.count) bytes, expected \(count)")
            }
        }
        switch type {
        case 0x04: try expect(4); return .uint32(UInt32(littleEndian: raw))
        case 0x05: try expect(8); return .uint64(UInt64(littleEndian: raw))
        case 0x08: try expect(1); return .bool(raw[0] != 0)
        case 0x0C: try expect(4); return .int32(Int32(littleEndian: raw))
        case 0x0D: try expect(8); return .int64(Int64(littleEndian: raw))
        case 0x18:
            guard let string = String(bytes: raw, encoding: .utf8) else {
                throw .corruptHeader("VariantDictionary string \(key) is not UTF-8")
            }
            return .string(string)
        case 0x42: return .bytes(raw)
        default: return .unknown(type: type, raw: raw)
        }
    }

    public func serialize() -> [UInt8] {
        var out = Self.version.littleEndianBytes
        for entry in entries {
            let (type, raw): (UInt8, [UInt8]) = switch entry.value {
            case .uint32(let v): (0x04, v.littleEndianBytes)
            case .uint64(let v): (0x05, v.littleEndianBytes)
            case .bool(let v): (0x08, [v ? 1 : 0])
            case .int32(let v): (0x0C, v.littleEndianBytes)
            case .int64(let v): (0x0D, v.littleEndianBytes)
            case .string(let v): (0x18, Array(v.utf8))
            case .bytes(let v): (0x42, v)
            case let .unknown(type, raw): (type, raw)
            }
            let key = Array(entry.key.utf8)
            out += [type] + Int32(key.count).littleEndianBytes + key + Int32(raw.count).littleEndianBytes + raw
        }
        out.append(0)
        return out
    }
}
