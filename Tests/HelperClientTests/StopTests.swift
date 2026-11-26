import XCTest
@testable import HelperClient

/// stop(): waiting commands are cancelled, the command in flight runs on to its answer on the dropped driver and
/// nothing is sent for it after that, and the next command goes to a new driver.
final class StopTests: FakeDriverTestCase {
    /// Waiting commands are cancelled at once, before the in-flight one is answered; that answer is delivered as it is,
    /// and the next command goes to a new driver, which signs in. Sent on the old driver after a change of account, it
    /// would go in the session of the account just replaced.
    func testStopCancelsWaitingCommandsAndTheNextGoesToANewDriver() {
        let clockedIn = timecard(in: "09:00", out: nil)
        startQueue(plan: [signIn, .answerAfter(0.5, .ok(clockedIn)), signIn, ok(clockedIn)])
        let clockIn = ask(.clockIn)
        let clockOut = ask(.clockOut)
        let sync = ask(.sync)
        XCTAssertTrue(waitUntil(seconds: 5) { requests.count == 2 }, "the clock-in was not sent")
        queue.stop()
        let afterStop = ask(.sync, as: "sync after the stop")
        wait(for: [clockIn, clockOut, sync, afterStop], timeout: 5)

        XCTAssertEqual(outcomeOrder, ["clock-out", "sync", "clock-in", "sync after the stop"])
        XCTAssertEqual(outcome("clock-out"), .cancelled)
        XCTAssertEqual(outcome("sync"), .cancelled)
        XCTAssertEqual(outcome("clock-in"), .success(clockedIn))
        XCTAssertEqual(outcome("sync after the stop"), .success(clockedIn))
        XCTAssertEqual(namesSent(), ["authenticate", "clock-in", "authenticate", "sync"])
        XCTAssertEqual(driversUsed(), [1, 1, 2, 2])
    }

    /// A stop while the credentials load: the command is cancelled, and nothing is sent, even once the credentials
    /// arrive. A stop comes before a quit or after the account changed: a request after it would go out from an app
    /// that is closing, or sign in the account just replaced.
    func testAStopWhileCredentialsLoadCancelsTheCommandAndSendsNothing() {
        let loading = XCTestExpectation(description: "credentials loading")
        let release = DispatchSemaphore(value: 0)
        startQueue(plan: [], credentials: {
            loading.fulfill()
            release.wait()
            return .stored(FakeDriverTestCase.storedCredentials)
        })
        let clockIn = ask(.clockIn)
        wait(for: [loading], timeout: 5)
        queue.stop()
        wait(for: [clockIn], timeout: 5)
        release.signal()
        letRun(for: 0.5)

        XCTAssertEqual(outcome("clock-in"), .cancelled)
        XCTAssertEqual(namesSent(), [])
    }

    /// A stop catching a punch that answers punch_unconfirmed: the punch is unconfirmed with its sync cancelled, that
    /// turn sends no sync, and a sync goes before the next command. The punch may have landed, so a sync is owed, but
    /// not on a driver the stop dropped.
    func testAStopCatchingAnUnconfirmedPunchOwesASyncBeforeTheNextCommand() {
        let afterPunch = timecard(in: nil, out: nil)
        startQueue(plan: [
            signIn, .answerAfter(0.5, .failed(.punchUnconfirmed, afterPunch)),
            signIn, ok(timecard(in: "09:00", out: nil)), ok(timecard(in: "09:00", out: "18:00")),
        ])
        let clockIn = ask(.clockIn)
        XCTAssertTrue(waitUntil(seconds: 5) { requests.count == 2 }, "the clock-in was not sent")
        queue.stop()
        wait(for: [clockIn], timeout: 5)
        letRun(for: 0.5)
        XCTAssertEqual(outcome("clock-in"), .punchUnconfirmed(afterPunch, followUpSync: .cancelled))
        XCTAssertEqual(namesSent(), ["authenticate", "clock-in"])

        let clockOut = ask(.clockOut)
        wait(for: [clockOut], timeout: 5)
        XCTAssertEqual(namesSent(), ["authenticate", "clock-in", "authenticate", "sync", "clock-out"])
    }
}
