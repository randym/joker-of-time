import XCTest
@testable import HelperClient

/// The deadline (requirement 2's hang guard): a request not answered in time discards its driver, its command's state
/// is unknown, and a sync comes before the next command.
final class HangTests: FakeDriverTestCase {
    /// Past the deadline, the driver is discarded and the command's state is unknown; the command waiting behind it is
    /// preceded by a sync on a new driver, which signs in, and the discarded driver's late answer is taken by no request.
    /// Without the deadline, one request that never ends holds every later command until the app quits; taken, the late
    /// answer, a refusal here, would be read as the new sign-in's.
    func testADriverPastItsDeadlineIsDiscardedAndTheNextCommandIsPrecededByASync() {
        let synced = timecard(in: "09:00", out: nil)
        let clockedOut = timecard(in: "09:00", out: "18:00")
        startQueue(plan: [
            signIn, .hangThenAnswer(.failed(.invalidCredentials, nil), lateBy: 0.3),
            .answerAfter(0.6, .ok(nil)), ok(synced), ok(clockedOut),
        ], timings: .oneSecond)
        let clockIn = ask(.clockIn)
        let clockOut = ask(.clockOut)
        wait(for: [clockIn, clockOut], timeout: 6)

        XCTAssertEqual(outcome("clock-in"), .stateUnknown)
        XCTAssertEqual(outcome("clock-out"), .success(clockedOut))
        XCTAssertEqual(namesSent(), ["authenticate", "clock-in", "authenticate", "sync", "clock-out"])
        XCTAssertEqual(driversUsed(), [1, 1, 2, 2, 2])
    }

    /// A clock command past its deadline: its state is unknown, the next command, a sync, pays the sync owed (one sync
    /// is sent), and the punch is not sent again. Sent again, a punch that landed before the deadline is punched twice.
    func testAClockCommandPastItsDeadlineIsStateUnknownAndTheNextSyncPaysTheSyncOwed() {
        let read = timecard(in: "09:00", out: nil)
        startQueue(plan: [signIn, .hangThenAnswer(.ok(nil), lateBy: 0), signIn, ok(read)], timings: .oneSecond)
        let clockIn = ask(.clockIn)
        let sync = ask(.sync)
        wait(for: [clockIn, sync], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .stateUnknown)
        XCTAssertEqual(outcome("sync"), .success(read))
        XCTAssertEqual(namesSent(), ["authenticate", "clock-in", "authenticate", "sync"])
    }
}
