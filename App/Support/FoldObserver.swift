import UIKit

/// The hinge state in the app's own terms. This file is the only one that touches the
/// hinge API (iOS 27.1 and later), so lowering the minimum iOS version only needs
/// availability checks here.
enum FoldStatus: Equatable {
    /// No hinge is reported: a device without one, or a view not yet in a window.
    case unavailable
    case unknown
    case closed
    case partiallyOpen
    case fullyOpen
}

struct FoldState: Equatable {
    var status: FoldStatus
    /// The hinge angle in degrees; `nil` when no hinge is reported.
    var angleDegrees: Double?

    static let unavailable = FoldState(status: .unavailable, angleDegrees: nil)
}

/// Reports the hinge of the screen a view is shown on.
@MainActor
final class FoldObserver {
    private(set) var state = FoldState.unavailable
    private let onChange: (FoldState) -> Void

    /// `onChange` runs with the state the system first reports and after every change.
    init(onChange: @escaping (FoldState) -> Void) {
        self.onChange = onChange
    }

    func attach(to view: UIView) {
        let interaction = UIHingeInteraction { [weak self] _, update in
            self?.receive(update.hinge)
        }
        view.addInteraction(interaction)
    }

    private func receive(_ hinge: UIHinge?) {
        let newState = hinge.map { FoldState(status: Self.status(of: $0), angleDegrees: $0.angle * 180 / .pi) }
            ?? .unavailable
        guard newState != state else { return }
        state = newState
        onChange(newState)
    }

    private static func status(of hinge: UIHinge) -> FoldStatus {
        switch hinge.status {
        case .closed: .closed
        case .partiallyOpen: .partiallyOpen
        case .fullyOpen: .fullyOpen
        case .unknown: .unknown
        @unknown default: .unknown
        }
    }
}
