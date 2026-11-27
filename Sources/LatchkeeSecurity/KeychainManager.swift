import Foundation
import LatchkeeCore
import LocalAuthentication
import Security

public enum KeychainError: Error, Equatable, Sendable {
    /// No saved key: never enrolled, removed, or invalidated because the set of
    /// enrolled fingerprints changed (`.biometryCurrentSet`).
    case notFound
    case cancelled
    case authenticationFailed
    /// The app isn't signed with the entitlement the data protection keychain needs.
    case missingEntitlement
    case unexpected(OSStatus)

    init(status: OSStatus) {
        switch status {
        case errSecItemNotFound: self = .notFound
        case errSecUserCanceled: self = .cancelled
        case errSecAuthFailed, errSecInteractionNotAllowed: self = .authenticationFailed
        case errSecMissingEntitlement: self = .missingEntitlement
        default: self = .unexpected(status)
        }
    }
}

/// Saves each database's composite key in the data protection keychain behind
/// Touch ID (design item 31, Decision 7).
///
/// The item is readable only after a Touch ID match with the fingerprints
/// enrolled when it was saved (`.biometryCurrentSet`), only while the Mac is
/// unlocked, and never leaves this Mac. Apple Watch and the login password are
/// not accepted. Items are keyed by the database ID from `BookmarkManager`.
public struct KeychainManager: Sendable {
    public static let defaultService = "io.github.ram-govi.latchkee.quick-unlock"
    let service: String

    public init(service: String = KeychainManager.defaultService) {
        self.service = service
    }

    /// True when this process is signed with the `keychain-access-groups`
    /// entitlement that the data protection keychain needs.
    ///
    /// Without it there is no way to bind the saved key to Touch ID, so Touch ID
    /// unlock is not offered. There is deliberately no fallback to the file-based
    /// login keychain: its items can't carry `.biometryCurrentSet`, so a Touch ID
    /// check there would only be an in-app gate in front of a readable secret.
    public static var isSupported: Bool {
        guard let task = SecTaskCreateFromSelf(kCFAllocatorDefault),
              let value = SecTaskCopyValueForEntitlement(task, "keychain-access-groups" as CFString, nil)
        else { return false }
        return ((value as? [String])?.isEmpty == false)
    }

    /// Saves (or replaces) the key for a database. Doesn't prompt.
    ///
    /// Throws `.missingEntitlement` when the app isn't signed for the data
    /// protection keychain; the key is then not saved anywhere.
    public func store(_ compositeHash: SecureBytes, for databaseID: UUID) throws(KeychainError) {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .biometryCurrentSet, &error)
        else {
            throw .unexpected(errSecParam)
        }
        remove(for: databaseID)
        var query = baseQuery(for: databaseID)
        query[kSecAttrAccessControl as String] = access
        // The CFData copy is released by the keychain call; it can't be wiped from here.
        query[kSecValueData as String] = compositeHash.withUnsafeBytes { Data($0) }
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    /// Reads the key, showing one Touch ID prompt with `reason`.
    public func load(for databaseID: UUID, reason: String) async throws(KeychainError) -> SecureBytes {
        let query = baseQuery(for: databaseID)
        let result: Result<SecureBytes, KeychainError> = await Task.detached {
            let context = LAContext()
            context.localizedReason = reason
            context.localizedFallbackTitle = ""  // no "Use Password…": the app has its own field
            var query = query
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            query[kSecUseAuthenticationContext as String] = context
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess, let data = item as? Data else {
                return .failure(status == errSecSuccess ? .unexpected(errSecDecode) : KeychainError(status: status))
            }
            var bytes = [UInt8](data)
            return .success(SecureBytes(consuming: &bytes))
        }.value
        return try result.get()
    }

    /// Removes the key for a database, if there is one.
    public func remove(for databaseID: UUID) {
        SecItemDelete(baseQuery(for: databaseID) as CFDictionary)
        SecItemDelete(legacyQuery(for: databaseID) as CFDictionary)
    }

    /// Removes every saved key (Settings › Turn Off Touch ID).
    public func removeAll() {
        let dpQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: true,
        ]
        SecItemDelete(dpQuery as CFDictionary)
        purgeLegacyItems()
    }

    /// Deletes keys that an earlier build saved in the file-based login keychain when
    /// it ran without the entitlement. Those items weren't bound to Touch ID, so
    /// they are removed on launch rather than read.
    public func purgeLegacyItems() {
        let legacyAllQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecUseDataProtectionKeychain as String: false,
        ]
        SecItemDelete(legacyAllQuery as CFDictionary)
    }

    func baseQuery(for databaseID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: databaseID.uuidString,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    /// Query for an item in the file-based login keychain. Used only to delete.
    func legacyQuery(for databaseID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: databaseID.uuidString,
            kSecUseDataProtectionKeychain as String: false,
        ]
    }
}
