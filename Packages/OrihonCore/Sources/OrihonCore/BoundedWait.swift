import Foundation

/// Waiting a limited time for work that cannot be cancelled, such as a blocking file write: the
/// caller goes on after the limit, and the work goes on too, to finish or fail on its own.
public enum BoundedWait {
    /// The task's value, or `nil` if it has not finished within `limit`.
    public static func value<T: Sendable>(of task: Task<T, Never>, within limit: Duration) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let outcome = FirstOutcome(continuation)
            let timer = Task {
                try? await Task.sleep(for: limit)
                outcome.resume(returning: nil)
            }
            Task {
                let value = await task.value
                outcome.resume(returning: value)
                timer.cancel()
            }
        }
    }
}

/// Resumes the continuation with whichever outcome comes first and ignores the other.
private final class FirstOutcome<T: Sendable>: @unchecked Sendable {
    // Only touched under `lock`.
    private var continuation: CheckedContinuation<T?, Never>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T?, Never>) {
        self.continuation = continuation
    }

    func resume(returning value: T?) {
        let first = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        first?.resume(returning: value)
    }
}
