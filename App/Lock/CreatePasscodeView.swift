import SwiftUI

/// Sets the vault's first passcode: states what a lock means, then asks for the passcode twice.
struct CreatePasscodeView: View {
    @Environment(AppModel.self) private var appModel

    private enum Step {
        case choose
        case confirm(String)
    }

    @State private var step = Step.choose
    @State private var digits = ""
    @State private var message: String?
    @State private var isWorking = false
    @FocusState private var isFieldFocused: Bool

    var body: some View {
        ActionCard(
            title: String(localized: "Create a passcode", comment: "Title of the card that sets the passcode for locked folders, the first time a folder is locked."),
            confirmTitle: confirmTitle,
            isWorking: isWorking,
            canConfirm: digits.count >= PasscodeRules.minimumLength,
            onCancel: { appModel.cancelPasscodePrompt() },
            onConfirm: advance
        ) {
            // Both consequences stay in view on both steps: they cannot be undone later.
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text(
                        "If you forget this passcode, it can’t be recovered, and everything you locked is lost.",
                        comment: "Warning on the card that creates the passcode.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                Label {
                    Text(
                        "Locked folders stay only on this iPhone. They aren’t in backups and don’t move to a new iPhone, so keep the originals on your Mac.",
                        comment: "Warning on the card that creates the passcode.")
                } icon: {
                    Image(systemName: "iphone")
                }
            }
            .font(.footnote)

            VStack(alignment: .leading, spacing: 6) {
                Text(fieldHeader)
                    .font(.subheadline.weight(.medium))
                PasscodeCardField(prompt: fieldPrompt, text: $digits, isFocused: $isFieldFocused)
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.warningText)
                } else {
                    Text(
                        "Use at least \(PasscodeRules.minimumLength) digits.",
                        comment: "Under the new passcode field. The placeholder is the shortest passcode allowed (4).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { isFieldFocused = true }
    }

    private var fieldHeader: String {
        if case .confirm = step {
            String(localized: "Enter it again", comment: "Above the passcode field, on the second step of creating a passcode.")
        } else {
            String(localized: "New passcode", comment: "Above the passcode field, on the first step of creating a passcode.")
        }
    }

    private var fieldPrompt: String {
        if case .confirm = step {
            String(localized: "Same passcode", comment: "Placeholder of the passcode field, on the second step of creating a passcode.")
        } else {
            PasscodeRules.fieldPrompt
        }
    }

    private var confirmTitle: String {
        if case .confirm = step {
            String(localized: "Set Passcode", comment: "Button that sets the new passcode, on the second step.")
        } else {
            String(localized: "Next", comment: "Button that goes on to typing the new passcode again.")
        }
    }

    private func advance() {
        switch step {
        case .choose:
            step = .confirm(digits)
            digits = ""
            message = nil
        case .confirm(let chosen):
            guard digits == chosen else {
                step = .choose
                digits = ""
                message = String(localized: "The passcodes didn’t match. Choose one again.", comment: "Under the passcode field when the second entry differed.")
                return
            }
            create(chosen)
        }
    }

    private func create(_ passcode: String) {
        isWorking = true
        Task {
            let result = await appModel.createPasscode(passcode)
            isWorking = false
            switch result {
            case .success:
                break
            case .wrongPasscode, .tooManyAttempts, .interrupted, .cancelled:
                step = .choose
                digits = ""
            case .failed(let text):
                step = .choose
                digits = ""
                message = text
            }
        }
    }
}
