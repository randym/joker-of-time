import XCTest
@testable import HelperClient

/// The order rule (requirement 4): one request at a time, the rest waiting in arrival order, and a sync joining a sync
/// that waits.
final class OrderTests: FakeHelperTestCase {
    /// Commands asked while one runs wait their turn in arrival order, and none is refused as busy. Out of order, a
    /// clock-out could land before the clock-in the user pressed first; refused, the press is lost.
    func testCommandsAskedDuringARunWaitTheirTurnInArrivalOrder() throws {
        try startQueue(plan: ["delay 0.5 " + ok(), ok(), ok()])
        let clockIn = ask(.clockIn)
        let sync = ask(.sync)
        let clockOut = ask(.clockOut)
        wait(for: [clockIn, sync, clockOut], timeout: 5)

        XCTAssertEqual(namesRead(), ["clock-in", "sync", "clock-out"])
        XCTAssertEqual(outcomeOrder, ["clock-in", "sync", "clock-out"])
        XCTAssertEqual([outcome("clock-in"), outcome("sync"), outcome("clock-out")], [.success(nil), .success(nil), .success(nil)])
    }

    /// A sync asked while a sync waits joins it: both callers hear its one answer, and one sync is sent. The timer and
    /// the menu both ask for syncs; without joining, each read of the site is paid twice.
    func testASyncAskedWhileASyncWaitsJoinsIt() throws {
        let read = timecard(in: "09:00", out: nil)
        try startQueue(plan: ["delay 0.5 " + ok(), ok(read)])
        let clockIn = ask(.clockIn)
        let first = ask(.sync, as: "first sync")
        let second = ask(.sync, as: "second sync")
        wait(for: [clockIn, first, second], timeout: 5)

        XCTAssertEqual(namesRead(), ["clock-in", "sync"])
        XCTAssertEqual(outcome("first sync"), .success(read))
        XCTAssertEqual(outcome("second sync"), .success(read))
    }

    /// A timecard is reported after its command shows as running and before that command's completion, and the queue
    /// then shows as idle. A caller deciding in its completion sees the state that answer applied, with no second sync.
    func testATimecardIsReportedBeforeItsCommandsCompletion() throws {
        let read = timecard(in: "09:00", out: nil)
        try startQueue(plan: [ok(read)])
        let sync = ask(.sync)
        wait(for: [sync], timeout: 5)

        XCTAssertEqual(heard, [
            .event(.running(.sync)),
            .event(.timecard(read)),
            .outcome("sync", .success(read)),
            .event(.running(nil)),
        ])
    }
}
