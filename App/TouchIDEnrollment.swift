import Foundation
import LatchkeeSecurity

/// Which databases have a Touch ID key saved, so the unlock screen knows whether
/// to offer Touch ID without touching the keychain (which would prompt).
///
/// The keychain is the source of truth: if the key was invalidated, the next
/// Touch ID attempt finds nothing and the database is removed from this list.
enum TouchIDEnrollment {
    private static let key = "touchIDDatabaseIDs"

    static func isEnrolled(_ id: UUID) -> Bool {
        ids.contains(id.uuidString)
    }

    static func setEnrolled(_ enrolled: Bool, for id: UUID) {
        var all = ids
        if enrolled { all.insert(id.uuidString) } else { all.remove(id.uuidString) }
        UserDefaults.standard.set(Array(all).sorted(), forKey: key)
    }

    static var hasAny: Bool { !ids.isEmpty }

    /// Settings › Turn Off Touch ID: deletes every saved key.
    static func removeAll() {
        KeychainManager().removeAll()
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static var ids: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }
}
