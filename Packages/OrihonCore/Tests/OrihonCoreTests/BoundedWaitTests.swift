import Foundation
import Testing
@testable import OrihonCore

struct BoundedWaitTests {
    @Test func workDoneInTimeGivesItsValue() async {
        let task = Task { 42 }
        let value = await BoundedWait.value(of: task, within: .seconds(30))
        #expect(value == 42)
    }

    /// The caller goes on after the limit, while the work, held up until released, goes on and
    /// still finishes.
    @Test func workStillRunningAtTheLimitGivesNothingAndGoesOn() async {
        let (gate, opener) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            for await _ in gate {}
            return 42
        }
        // Released long after the limit, so a wait without one would see the value, not nothing.
        Task {
            try? await Task.sleep(for: .seconds(2))
            opener.finish()
        }
        let start = ContinuousClock.now
        let value = await BoundedWait.value(of: task, within: .milliseconds(50))
        #expect(value == nil)
        #expect(ContinuousClock.now - start < .seconds(1))
        #expect(await task.value == 42)
    }
}
