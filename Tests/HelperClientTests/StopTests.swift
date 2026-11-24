import XCTest
@testable import HelperClient

/// stop() (requirement 3): waiting commands are cancelled, the command in flight is answered and sends nothing more,
/// and the next command starts a fresh helper.
final class StopTests: FakeHelperTestCase {
    /// Waiting commands are cancelled at once, before the in-flight one is answered; that answer is delivered as it
    /// is, and the next command goes to a new helper while the old one is still exiting. Held until the old helper
    /// exits, the next command would wait out its browser's close.
    func testStopCancelsWaitingCommandsAndTheNextGoesToANewHelper() throws {
        let clockedIn = timecard(in: "09:00", out: nil)
        try startQueue(plan: ["delay 0.5 " + ok(clockedIn), ok(clockedIn)])
        let clockIn = ask(.clockIn)
        let clockOut = ask(.clockOut)
        let sync = ask(.sync)
        queue.stop()
        let afterStop = ask(.sync, as: "sync after the stop")
        wait(for: [clockIn, clockOut, sync, afterStop], timeout: 5)

        XCTAssertEqual(outcomeOrder, ["clock-out", "sync", "clock-in", "sync after the stop"])
        XCTAssertEqual(outcome("clock-out"), .cancelled)
        XCTAssertEqual(outcome("sync"), .cancelled)
        XCTAssertEqual(outcome("clock-in"), .success(clockedIn))
        XCTAssertEqual(outcome("sync after the stop"), .success(clockedIn))
        let pids = pidsRead()
        XCTAssertEqual(Set(pids).count, 2)
        if let stopped = pids.first {
            XCTAssertEqual(kill(stopped, 0), 0, "the stopped helper had exited before the next command was sent")
        }
    }

    /// A stop while the credentials load, between a sign-in's steps: the command is cancelled, and nothing more is
    /// sent, even once the credentials arrive. A stop comes before a quit or after the account changed: a sign-in
    /// after it would start a helper the app is closing, or sign in the account just replaced.
    func testAStopWhileCredentialsLoadCancelsTheCommandAndSendsNothingMore() throws {
        let loading = XCTestExpectation(description: "credentials loading")
        let release = DispatchSemaphore(value: 0)
        try startQueue(plan: [failed(.authenticationRequired)], credentials: {
            loading.fulfill()
            release.wait()
            return FakeHelperTestCase.storedCredentials
        })
        let clockIn = ask(.clockIn)
        wait(for: [loading], timeout: 5)
        queue.stop()
        wait(for: [clockIn], timeout: 5)
        release.signal()
        letRun(for: 0.5)

        XCTAssertEqual(outcome("clock-in"), .cancelled)
        XCTAssertEqual(namesRead(), ["clock-in"])
    }

    /// A stop catching a punch that answers punch_unconfirmed: the punch is unconfirmed with its sync cancelled, that
    /// turn sends no sync, and a sync goes before the next command. The punch may have landed, so a sync is owed, but
    /// not on a helper the stop is closing.
    func testAStopCatchingAnUnconfirmedPunchOwesASyncBeforeTheNextCommand() throws {
        let afterClick = timecard(in: nil, out: nil)
        try startQueue(plan: [
            "delay 0.5 " + failed(.punchUnconfirmed, afterClick),
            ok(timecard(in: "09:00", out: nil)),
            ok(timecard(in: "09:00", out: "18:00")),
        ])
        let clockIn = ask(.clockIn)
        queue.stop()
        wait(for: [clockIn], timeout: 5)
        letRun(for: 0.5)
        XCTAssertEqual(outcome("clock-in"), .punchUnconfirmed(afterClick, followUpSync: .cancelled))
        XCTAssertEqual(namesRead(), ["clock-in"])

        let clockOut = ask(.clockOut)
        wait(for: [clockOut], timeout: 5)
        XCTAssertEqual(namesRead(), ["clock-in", "sync", "clock-out"])
    }
}
