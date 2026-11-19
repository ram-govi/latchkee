import LocalAuthentication

/// Why Touch ID didn't unlock, and what the unlock screen should say.
public enum UnlockFallback: Equatable, Sendable {
    /// The user cancelled; show the password field without a message.
    case cancelled
    /// The saved key is gone, most likely because fingerprints were added or removed.
    case keyInvalidated
    /// Too many failed attempts; macOS needs the login password before Touch ID works again.
    case lockedOut
    case notAvailable
    case failed(String)

    public var message: String? {
        switch self {
        case .cancelled: nil
        case .keyInvalidated:
            "Touch ID was turned off for this database because your fingerprints changed. Enter the master password to turn it on again."
        case .lockedOut:
            "Touch ID is locked after too many attempts. Enter the master password."
        case .notAvailable:
            "Touch ID isn't available. Enter the master password."
        case .failed(let detail):
            "Touch ID didn't unlock the database (\(detail)). Enter the master password."
        }
    }

    /// Whether the saved key should be forgotten.
    public var forgetsKey: Bool { self == .keyInvalidated }
}

/// Touch ID availability and error mapping (design item 32). Shows no prompts.
public enum BiometricService {
    /// True when this Mac has Touch ID with at least one fingerprint enrolled.
    public static var isAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// True when Touch ID exists but is locked out after failed attempts.
    public static var isLockedOut: Bool {
        var error: NSError?
        _ = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return error?.code == LAError.biometryLockout.rawValue
    }

    public static func fallback(for error: KeychainError, lockedOut: Bool = isLockedOut) -> UnlockFallback {
        switch error {
        case .cancelled: .cancelled
        case .notFound: .keyInvalidated
        case .authenticationFailed: lockedOut ? .lockedOut : .failed("not recognised")
        case .missingEntitlement: .failed("the app isn't signed for the keychain")
        case .unexpected(let status): .failed("error \(status)")
        }
    }
}
