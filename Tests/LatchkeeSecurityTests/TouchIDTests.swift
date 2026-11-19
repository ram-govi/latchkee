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
