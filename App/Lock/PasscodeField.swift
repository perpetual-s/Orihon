import SwiftUI

/// The rules a new passcode must meet.
enum PasscodeRules {
    static let minimumLength = 4
    /// Long enough for any passcode a person types on a number pad; it bounds the field.
    static let maximumLength = 32

    /// The placeholder of a field that takes the passcode, entering or choosing it.
    static var fieldPrompt: String {
        String(localized: "Passcode", comment: "Placeholder of the passcode field.")
    }
}

/// A secure number-pad field that keeps only digits.
struct PasscodeField: View {
    let prompt: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        SecureField(prompt, text: $text)
            .keyboardType(.numberPad)
            // Marked as a one-time code so the system never offers to save it as an account
            // password: it opens this vault only and must not reach the password manager.
            .textContentType(.oneTimeCode)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .font(.title3.monospacedDigit())
            .focused(isFocused)
            .onChange(of: text) { _, newValue in
                let digits = String(newValue.filter(\.isASCIIDigitCharacter).prefix(PasscodeRules.maximumLength))
                if digits != newValue { text = digits }
            }
    }
}

private extension Character {
    var isASCIIDigitCharacter: Bool { isASCII && isNumber }
}

/// The passcode field as it appears on a card: the plain field on a filled, rounded background.
struct PasscodeCardField: View {
    let prompt: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        PasscodeField(prompt: prompt, text: $text, isFocused: isFocused)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
