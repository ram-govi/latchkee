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

    /// Saves (or replaces) the key for a database. Doesn't prompt.
    ///
    /// Uses the Data Protection Keychain (`.biometryCurrentSet`) when the app
    /// has the `keychain-access-groups` entitlement, and falls back to the
    /// standard macOS Keychain for ad-hoc / unsigned builds.
    public func store(_ compositeHash: SecureBytes, for databaseID: UUID) throws(KeychainError) {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .biometryCurrentSet, &error)
        else {
            throw .unexpected(errSecParam)
        }
        remove(for: databaseID)
        let data = compositeHash.withUnsafeBytes { Data($0) }
        var query = baseQuery(for: databaseID)
        query[kSecAttrAccessControl as String] = access
        // The CFData copy is released by the keychain call; it can't be wiped from here.
        query[kSecValueData as String] = data
        let status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecMissingEntitlement {
            var legacy = legacyQuery(for: databaseID)
            legacy[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            legacy[kSecValueData as String] = data
            let legacyStatus = SecItemAdd(legacy as CFDictionary, nil)
            guard legacyStatus == errSecSuccess else { throw KeychainError(status: legacyStatus) }
            return
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    /// Reads the key, showing one Touch ID prompt with `reason`.
    public func load(for databaseID: UUID, reason: String) async throws(KeychainError) -> SecureBytes {
        let query = baseQuery(for: databaseID)
        let dpResult: Result<SecureBytes, KeychainError> = await Task.detached {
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

        if case .failure(.missingEntitlement) = dpResult {
            return try await loadLegacyWithBiometrics(for: databaseID, reason: reason)
        }
        return try dpResult.get()
    }

    private func loadLegacyWithBiometrics(for databaseID: UUID, reason: String) async throws(KeychainError) -> SecureBytes {
        var checkQuery = legacyQuery(for: databaseID)
        checkQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        let existsStatus = SecItemCopyMatching(checkQuery as CFDictionary, nil)
        if existsStatus != errSecSuccess {
            throw KeychainError(status: existsStatus)
        }

        let context = LAContext()
        context.localizedFallbackTitle = ""
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            if !ok { throw KeychainError.authenticationFailed }
        } catch let error as KeychainError {
            throw error
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel:
                throw KeychainError.cancelled
            default:
                throw KeychainError.authenticationFailed
            }
        } catch {
            throw KeychainError.authenticationFailed
        }

        var readQuery = legacyQuery(for: databaseID)
        readQuery[kSecReturnData as String] = true
        readQuery[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(readQuery as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            throw status == errSecSuccess ? KeychainError.unexpected(errSecDecode) : KeychainError(status: status)
        }
        var bytes = [UInt8](data)
        return SecureBytes(consuming: &bytes)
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
        let legacyAllQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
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

    func legacyQuery(for databaseID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: databaseID.uuidString,
        ]
    }
}
