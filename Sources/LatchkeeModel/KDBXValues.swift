import Foundation
import LatchkeeCore

/// Decoding of KDBX value encodings used by the model views.
enum KDBXValues {
    /// Seconds from 0001-01-01T00:00:00Z to 1970-01-01T00:00:00Z.
    static let secondsFromYear1To1970: Int64 = 62_135_596_800

    /// KDBX 4 stores times as base64 of an Int64 LE count of seconds since
    /// 0001-01-01 UTC. KDBX 3 (and some writers) use ISO 8601 text; both are read.
    static func date(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if let data = Data(base64Encoded: text), data.count == 8 {
            let seconds = data.withUnsafeBytes { Int64(littleEndian: $0.loadUnaligned(as: Int64.self)) }
            return Date(timeIntervalSince1970: TimeInterval(seconds - secondsFromYear1To1970))
        }
        return try? Date(text, strategy: .iso8601)
    }

    static let zeroUUID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// KDBX UUIDs are base64 of 16 bytes.
    static func uuid(_ text: String?) -> UUID? {
        guard let text, let data = Data(base64Encoded: text), data.count == 16 else { return nil }
        let b = [UInt8](data)
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// KDBX 4 time text: base64 of Int64 LE seconds since 0001-01-01 UTC.
    /// Fractions of a second are dropped, as KeePass does.
    static func encode(_ date: Date) -> String {
        let seconds = Int64(date.timeIntervalSince1970.rounded(.down)) + secondsFromYear1To1970
        return withUnsafeBytes(of: seconds.littleEndian) { Data($0).base64EncodedString() }
    }

    static func encode(_ uuid: UUID) -> String {
        withUnsafeBytes(of: uuid.uuid) { Data($0).base64EncodedString() }
    }

    static func bool(_ text: String?) -> Bool? {
        switch text?.lowercased() {
        case "true": true
        case "false": false
        default: nil
        }
    }

    static func int(_ text: String?) -> Int? {
        text.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }
}

/// Timestamps shared by groups and entries (`<Times>`).
public struct ItemTimes: Equatable, Sendable {
    public let creation: Date?
    public let lastModification: Date?
    public let lastAccess: Date?
    public let expiry: Date?
    public let expires: Bool
    public let usageCount: Int?
    public let locationChanged: Date?

    init(_ node: KDBXNode?) {
        func date(_ name: String) -> Date? { KDBXValues.date(node?.child(named: name)?.text) }
        creation = date("CreationTime")
        lastModification = date("LastModificationTime")
        lastAccess = date("LastAccessTime")
        expiry = date("ExpiryTime")
        expires = KDBXValues.bool(node?.child(named: "Expires")?.text) ?? false
        usageCount = KDBXValues.int(node?.child(named: "UsageCount")?.text)
        locationChanged = date("LocationChanged")
    }

    /// True when the item is set to expire and the expiry time has passed.
    public func isExpired(at now: Date = Date()) -> Bool {
        guard expires, let expiry else { return false }
        return expiry <= now
    }
}
