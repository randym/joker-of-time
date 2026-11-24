import XCTest
@testable import HelperClient

/// Starting the helper (requirement 2, and the design ruling's F): node that can't be run is its own outcome, and the
/// launch can be set after the queue is made.
final class LaunchTests: FakeHelperTestCase {
    /// node that can't be started: node not found, not unknown. The user is told to fix the node path (NodeNotFound)
    /// instead of something went wrong.
    func testNodeThatCannotStartIsNodeNotFound() throws {
        let fake = try writePlan([])
        let missing = plan.deletingLastPathComponent().appendingPathComponent("missing-node")
        startQueue(launch: HelperLaunch(node: missing, helper: fake.helper, environment: fake.environment))
        let sync = ask(.sync)
        wait(for: [sync], timeout: 5)

        XCTAssertEqual(outcome("sync"), .nodeNotFound)
    }

    /// A request whose write fails never reached the helper: it is written once more, to a fresh helper, and that
    /// helper's answer is the command's. Taken as sent to a helper that died, a clock-in that reached no helper would be
    /// state unknown, and the user told something went wrong.
    func testARequestWhoseWriteFailsGoesOnceToAFreshHelper() throws {
        let clockedIn = timecard(in: "09:00", out: nil)
        // The sync's fake closes its input before it answers and holds on after, so the clock-in sent at that answer
        // finds it running, and its write fails.
        try startQueue(plan: ["hold last " + ok(), ok(clockedIn)])
        let sync = ask(.sync)
        let clockIn = ask(.clockIn)
        wait(for: [sync, clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .success(clockedIn))
        XCTAssertEqual(namesRead(), ["sync", "clock-in"])
        XCTAssertEqual(Set(pidsRead()).count, 2)
    }

    /// A launch set after the queue is made takes effect at the next start, and none set is node not found. The app
    /// keeps one queue for its life and finds node later, or again when the setting changes: a second queue would be
    /// a second helper with no order between the two.
    func testALaunchSetAfterInitTakesEffectAtTheNextStart() throws {
        let fake = try writePlan([ok()])
        startQueue(launch: nil)
        let before = ask(.sync, as: "before a launch is set")
        wait(for: [before], timeout: 5)
        queue.setLaunch(fake)
        let after = ask(.sync, as: "after the launch is set")
        wait(for: [after], timeout: 5)

        XCTAssertEqual(outcome("before a launch is set"), .nodeNotFound)
        XCTAssertEqual(outcome("after the launch is set"), .success(nil))
    }
}
