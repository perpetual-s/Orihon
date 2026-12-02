import LocalAuthentication

/// The kind of biometrics this device has enrolled, which names the switch and the button.
enum Biometry {
    case faceID
    case touchID
    case opticID

    /// The enrolled kind; nil when no face or finger is enrolled, the device has no biometrics,
    /// or Orihon was refused Face ID. Locked out after failed matches still counts as enrolled,
    /// so the switch does not vanish until the device passcode is entered.
    static func enrolled() -> Biometry? {
        let context = LAContext()
        var error: NSError?
        let canEvaluate = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        guard canEvaluate || error?.code == LAError.Code.biometryLockout.rawValue else { return nil }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return nil
        }
    }

    /// Apple's name for it in the current language (Simplified Chinese, for one, has its own).
    var name: String {
        switch self {
        case .faceID: String(localized: "Face ID", comment: "Apple's face recognition. Use the name Apple uses in this language.")
        case .touchID: String(localized: "Touch ID", comment: "Apple's fingerprint recognition. Use the name Apple uses in this language.")
        case .opticID: String(localized: "Optic ID", comment: "Apple's iris recognition. Use the name Apple uses in this language.")
        }
    }

    /// The Settings switch's name and the passcode card's button's label: "Unlock with Face ID".
    static func unlockWith(_ biometry: Biometry) -> String {
        String(
            localized: "Unlock with \(biometry.name)",
            comment: "Settings switch, and the label of the passcode card's button that asks for a face or finger. The placeholder is Face ID, Touch ID or Optic ID, as this language names it.")
    }

    var symbolName: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        }
    }
}
