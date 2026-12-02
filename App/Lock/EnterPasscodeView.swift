import SwiftUI

/// Unlocks the vault. A wrong passcode clears the field and says so inline. After too many wrong
/// passcodes the vault refuses to check another for a while; the card shows the wait counting
/// down and keeps Unlock disabled until it is over.
///
/// With biometric unlock on, the face or finger prompt has already been shown on its own before
/// this card (see `AppModel.askToUnlock`), so the card never asks by itself, which would loop
/// after a cancel. A button beside the field asks again. Asking is not a passcode try, so it
/// works during a wait. The keyboard comes back only once that prompt ends without unlocking,
/// and nothing on the card changes size while the prompt is up.
struct EnterPasscodeView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var digits = ""
    @State private var message: String?
    @State private var isWorking = false
    @State private var isAskingBiometrics = false
    /// When the vault will check a passcode again. Only for display: the vault enforces the wait
    /// on its own clock, so changing the date cannot shorten it.
    @State private var waitEnds: Date?
    @FocusState private var isFieldFocused: Bool

    /// `message` is why the face or finger prompt before the card did not open the vault.
    init(message: String? = nil) {
        _message = State(initialValue: message)
    }

    /// Read from the model, which keeps it current before the card is shown.
    private var biometry: Biometry? {
        appModel.isBiometricUnlockOn ? appModel.biometry : nil
    }

    var body: some View {
        ActionCard(
            title: String(localized: "Enter passcode", comment: "Title of the card that asks for the passcode of locked folders."),
            confirmTitle: String(localized: "Unlock", comment: "Button of the passcode card: opens the locked folders."),
            isWorking: isWorking,
            // Not while the system asks for a face or finger: a passcode unlock landing under
            // that prompt would open the vault while the privacy cover is being held back.
            canConfirm: !digits.isEmpty && waitEnds == nil && !isAskingBiometrics,
            onCancel: { appModel.cancelPasscodePrompt() },
            onConfirm: unlock
        ) {
            HStack(spacing: 10) {
                // Left enabled while the passcode is checked, so the keyboard stays up for
                // another try; the passcode being checked was already copied.
                PasscodeCardField(prompt: PasscodeRules.fieldPrompt, text: $digits, isFocused: $isFieldFocused)
                if let biometry {
                    Button(action: askForBiometrics) {
                        Image(systemName: biometry.symbolName)
                            .font(.title2)
                            .frame(maxHeight: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(Text(Biometry.unlockWith(biometry)))
                    .disabled(isAskingBiometrics || isWorking)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if message != nil || waitEnds != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let message {
                        Text(message)
                    }
                    if let waitEnds {
                        // A timer that stops at zero. A relative date would start counting up
                        // again if the wait ran over or the date was changed.
                        Text(
                            "Too many wrong passcodes. Try again in \(Text(timerInterval: min(Date.now, waitEnds)...waitEnds, countsDown: true)).",
                            comment: "On the passcode card. The placeholder is a countdown timer such as 4:59.")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.warningText)
            }
        }
        .onAppear { isFieldFocused = true }
        // A wait left over from an earlier visit to this card, or from before a relaunch.
        .task { await rereadWait() }
        // The date may have been changed while the app was away; the vault's clock was not.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await rereadWait() } }
        }
        .task(id: waitEnds) { await clearWaitWhenOver() }
    }

    private func unlock() {
        let passcode = digits
        isWorking = true
        message = nil
        Task {
            let result = await appModel.unlock(passcode: passcode)
            isWorking = false
            switch result {
            case .success:
                break
            case .wrongPasscode(let waitSeconds):
                digits = ""
                message = waitSeconds > 0
                    ? String(localized: "Wrong passcode.", comment: "On the passcode card, above a line saying how long to wait.")
                    : String(localized: "Wrong passcode. Try again.", comment: "On the passcode card.")
                startWait(seconds: waitSeconds)
                isFieldFocused = true
            case .tooManyAttempts(let waitSeconds):
                digits = ""
                startWait(seconds: waitSeconds)
            case .interrupted:
                digits = ""
                isFieldFocused = true
            case .cancelled:
                break
            case .failed(let text):
                digits = ""
                message = text
            }
        }
    }

    /// Leaves the message and the field as they are while the prompt is up, so the card keeps
    /// its size behind it.
    private func askForBiometrics() {
        guard !isAskingBiometrics else { return }
        isAskingBiometrics = true
        Task {
            let result = await appModel.unlockWithBiometrics()
            isAskingBiometrics = false
            switch result {
            case .success:
                return
            case .failed(let text):
                message = text
            case .cancelled, .interrupted, .wrongPasscode, .tooManyAttempts:
                break
            }
            isFieldFocused = true
        }
    }

    private func startWait(seconds: Int) {
        guard seconds > 0 else { return }
        waitEnds = Date(timeIntervalSinceNow: TimeInterval(seconds))
    }

    /// Ends the countdown, then asks the vault. If its clock says time is left (the date was
    /// changed, or the two clocks rounded differently), the countdown restarts with what remains.
    private func clearWaitWhenOver() async {
        guard let waitEnds else { return }
        try? await Task.sleep(for: .seconds(max(0, waitEnds.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        await rereadWait()
    }

    /// Sets the countdown from the vault's own clock, the only one that decides.
    private func rereadWait() async {
        let remaining = await appModel.unlockWaitSeconds()
        waitEnds = remaining > 0 ? Date(timeIntervalSinceNow: TimeInterval(remaining)) : nil
    }
}
