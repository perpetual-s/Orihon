import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Counts the fingers on a view without taking part in recognizing anything: it never
/// recognizes, never delays or cancels touches, and no recognizer that recognizes can
/// stop it from counting.
///
/// The reader uses the count to hand a touch to the pinch as soon as a second finger
/// lands, before the first finger's drag can start a page turn or a curl.
final class FingerCountRecognizer: UIGestureRecognizer {
    /// Called after each finger lands or lifts, with the fingers now down.
    var onChange: ((Int) -> Void)?

    private var fingerCount = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        fingerCount += touches.count
        onChange?(fingerCount)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        lift(touches)
    }

    override func reset() {
        super.reset()
        guard fingerCount != 0 else { return }
        fingerCount = 0
        onChange?(0)
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    private func lift(_ touches: Set<UITouch>) {
        fingerCount = max(fingerCount - touches.count, 0)
        onChange?(fingerCount)
        // Done with this touch; ending here resets it for the next one.
        if fingerCount == 0 {
            state = .failed
        }
    }
}
