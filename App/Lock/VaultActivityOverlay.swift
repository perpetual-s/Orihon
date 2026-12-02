import SwiftUI

/// Blocks the library while a long operation runs and shows how far it is. An import can be
/// cancelled from it; a lock or a lock's removal cannot, since each has a point of no return.
struct VaultActivityOverlay: View {
    let activity: VaultActivity
    /// Stops the operation, when it is one that can be stopped (`VaultActivity.canCancel`).
    var cancel: (() -> Void)?

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.25))
                .ignoresSafeArea()
            VStack(spacing: 12) {
                // Read as one, as before there was a button: the message, then how far it is.
                VStack(spacing: 12) {
                    Text(activity.message)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    if activity.totalFiles > 0 {
                        ProgressView(value: Double(activity.completedFiles), total: Double(activity.totalFiles))
                        Text(
                            "\(activity.completedFiles) of \(activity.totalFiles) files",
                            comment: "Progress of a lock, a lock's removal or an import: files done, then files in all.")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                }
                .accessibilityElement(children: .combine)
                if activity.canCancel, let cancel {
                    Button("Cancel", role: .cancel, action: cancel)
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                        .disabled(activity.isCancelling)
                }
            }
            .padding(24)
            .frame(maxWidth: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(32)
        }
    }
}
