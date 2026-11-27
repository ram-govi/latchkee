import Foundation
import LatchkeeCore
@testable import LatchkeeSecurity
import Security
import Testing

@Suite("Touch ID support")
struct TouchIDTests {
    @Test func keychainStatusMapping() {
        #expect(KeychainError(status: errSecItemNotFound) == .notFound)
        #expect(KeychainError(status: errSecUserCanceled) == .cancelled)
        #expect(KeychainError(status: errSecAuthFailed) == .authenticationFailed)
        #expect(KeychainError(status: errSecMissingEntitlement) == .missingEntitlement)
        #expect(KeychainError(status: -1) == .unexpected(-1))
    }

    @Test func fallbackMapping() {
        #expect(BiometricService.fallback(for: .cancelled) == .cancelled)
        #expect(BiometricService.fallback(for: .cancelled).message == nil)
        #expect(BiometricService.fallback(for: .notFound) == .keyInvalidated)
        #expect(BiometricService.fallback(for: .notFound).forgetsKey)
        #expect(BiometricService.fallback(for: .authenticationFailed, lockedOut: true) == .lockedOut)
        #expect(BiometricService.fallback(for: .authenticationFailed, lockedOut: false) != .lockedOut)
        #expect(!BiometricService.fallback(for: .authenticationFailed, lockedOut: false).forgetsKey)
        #expect(BiometricService.fallback(for: .missingEntitlement) == .unsupportedBuild)
        #expect(BiometricService.fallback(for: .missingEntitlement).forgetsKey)
    }

    /// Without the entitlement the key must not be saved anywhere: no fallback
    /// to the file-based login keychain, where Touch ID can't protect it.
    @Test func unsignedBuildSavesNoKey() throws {
        guard !KeychainManager.isSupported else { return }  // only meaningful unsigned
        let manager = KeychainManager(service: "io.github.ram-govi.latchkee.tests.\(UUID().uuidString)")
        let id = UUID()
        defer { manager.removeAll() }
        let key = try CompositeKey(password: "test")
        #expect(throws: KeychainError.missingEntitlement) {
            try manager.store(key.compositeHash(), for: id)
        }
        var query = manager.legacyQuery(for: id)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        #expect(SecItemCopyMatching(query as CFDictionary, nil) == errSecItemNotFound)
    }

    @Test func legacyQueryTargetsFileKeychainOnly() {
        let query = KeychainManager(service: "test").legacyQuery(for: UUID())
        #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == false)
    }

    @Test func queryUsesDataProtectionKeychainKeyedByDatabase() {
        let id = UUID()
        let query = KeychainManager(service: "test").baseQuery(for: id)
        #expect(query[kSecAttrAccount as String] as? String == id.uuidString)
        #expect(query[kSecAttrService as String] as? String == "test")
        #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
    }

    @Test func compositeKeyRoundTripsThroughItsHash() throws {
        let key = try CompositeKey(password: "test")
        let restored = try CompositeKey(compositeHash: key.compositeHash())
        #expect(restored.compositeHash() == key.compositeHash())
        #expect(throws: KDBXError.self) { try CompositeKey(compositeHash: SecureBytes(count: 31)) }
    }
}
