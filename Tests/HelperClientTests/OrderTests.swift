import XCTest
@testable import HelperClient

/// The order rule (requirement 4): one request at a time, the rest waiting in arrival order, and a sync joining a sync
/// that waits.
final class OrderTests: FakeDriverTestCase {
    /// Commands asked while one runs wait their turn in arrival order, and none is refused as busy. Out of order, a
    /// clock-out could land before the clock-in the user pressed first; refused, the press is lost.
    func testCommandsAskedDuringARunWaitTheirTurnInArrivalOrder() {
        startQueue(plan: [signIn, .answerAfter(0.5, .ok(nil)), ok(), ok()])
        let clockIn = ask(.clockIn)
        let sync = ask(.sync)
        let clockOut = ask(.clockOut)
        wait(for: [clockIn, sync, clockOut], timeout: 5)

        XCTAssertEqual(namesSent(), ["authenticate", "clock-in", "sync", "clock-out"])
        XCTAssertEqual(outcomeOrder, ["clock-in", "sync", "clock-out"])
        XCTAssertEqual([outcome("clock-in"), outcome("sync"), outcome("clock-out")], [.success(nil), .success(nil), .success(nil)])
    }

    /// A sync asked while a sync waits joins it: both callers hear its one answer, and one sync is sent. The timer and
    /// the menu both ask for syncs; without joining, each read of the site is paid twice.
    func testASyncAskedWhileASyncWaitsJoinsIt() {
        let read = timecard(in: "09:00", out: nil)
        startQueue(plan: [signIn, .answerAfter(0.5, .ok(nil)), ok(read)])
        let clockIn = ask(.clockIn)
        let first = ask(.sync, as: "first sync")
        let second = ask(.sync, as: "second sync")
        wait(for: [clockIn, first, second], timeout: 5)

        XCTAssertEqual(namesSent(), ["authenticate", "clock-in", "sync"])
        XCTAssertEqual(outcome("first sync"), .success(read))
        XCTAssertEqual(outcome("second sync"), .success(read))
    }

    /// A sync asked behind another waiting command doesn't join an earlier waiting sync: it gets a sync of its own,
    /// after that command. Joined, its caller would hear a timecard read before the punch it queued behind.
    func testASyncAskedBehindAWaitingCommandGetsItsOwnSyncAfterIt() {
        let notClockedIn = timecard(in: nil, out: nil)
        let clockedIn = timecard(in: "09:00", out: nil)
        startQueue(plan: [signIn, .answerAfter(0.5, .ok(nil)), ok(notClockedIn), ok(clockedIn), ok(clockedIn)])
        let running = ask(.sync, as: "running sync")
        let syncA = ask(.sync, as: "sync A")
        let clockIn = ask(.clockIn)
        let syncB = ask(.sync, as: "sync B")
        wait(for: [running, syncA, clockIn, syncB], timeout: 5)

        XCTAssertEqual(namesSent(), ["authenticate", "sync", "sync", "clock-in", "sync"])
        XCTAssertEqual(outcome("sync A"), .success(notClockedIn))
        XCTAssertEqual(outcome("sync B"), .success(clockedIn))
    }

    /// Every completion of a joined sync hears each caller that joined it, in the order they asked, and an unconfirmed
    /// punch hears its own, not its follow-up sync's. Told only its own, each caller decides alone: one refusal puts up
    /// LoginFailed twice, or one answer shows a manual Sync's CannotReachSite and schedules a wake's retry.
    func testEachCompletionOfATurnHearsEveryCallerThatJoinedIt() {
        startQueue(plan: [signIn, .answerAfter(0.5, .failed(.punchUnconfirmed, nil)), ok(), ok()])
        let clockIn = ask(.clockIn)
        let first = ask(.sync, as: "first sync")
        let second = ask(.sync, as: "second sync")
        wait(for: [clockIn, first, second], timeout: 5)

        XCTAssertEqual(namesSent(), ["authenticate", "clock-in", "sync", "sync"])
        XCTAssertEqual(callersHeard["clock-in"], ["clock-in"])
        XCTAssertEqual(callersHeard["first sync"], ["first sync", "second sync"])
        XCTAssertEqual(callersHeard["second sync"], ["first sync", "second sync"])
    }
}
