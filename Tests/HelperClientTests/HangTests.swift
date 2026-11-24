import XCTest
@testable import HelperClient

/// The hang guard (requirement 9): a helper that doesn't answer in time, or dies, leaves its command's state unknown,
/// and a sync comes before the next command.
final class HangTests: FakeHelperTestCase {
    /// A hang: the helper is ended at the deadline, the command's state is unknown, and the next command is preceded
    /// by a sync whose timecard is reported. Without the guard, one hung browser holds every later command until the
    /// app quits.
    func testAHungHelperIsEndedAndTheNextCommandIsPrecededByASync() throws {
        let synced = timecard(in: "09:00", out: nil)
        let clockedOut = timecard(in: "09:00", out: "18:00")
        try startQueue(plan: ["hang", ok(synced), ok(clockedOut)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 6)
        XCTAssertEqual(outcome("clock-in"), .stateUnknown)

        let clockOut = ask(.clockOut)
        wait(for: [clockOut], timeout: 5)
        XCTAssertEqual(namesRead(), ["clock-in", "sync", "clock-out"])
        XCTAssertEqual(Set(pidsRead()).count, 2)
        XCTAssertEqual(reportedTimecards, [synced, clockedOut])
    }

    /// A helper that ignores terminate, with a child holding its stdout, is killed after the grace, and the turn
    /// settles on its exit, before the child lets go. Settled on the output's end, the queue would wait on whatever
    /// the helper left behind.
    func testAHelperIgnoringTerminateIsKilledAndTheTurnSettlesOnItsExit() throws {
        let deadlinesOfOneSecond = HelperTimings(authenticate: 1, sync: 1, clock: 1, browserClose: 1, shutdown: 1)
        try startQueue(plan: ["hang-past-terminate"], timings: deadlinesOfOneSecond)
        let sync = ask(.sync)
        // The deadline and the grace end at about 2 s; the child holds stdout for 5.
        wait(for: [sync], timeout: 4)

        XCTAssertEqual(outcome("sync"), .stateUnknown)
    }

    /// A helper that dies on its own while a child it left holds its stdout is settled once the browserClose grace has
    /// passed from its exit, not at the command's deadline. Waiting on that output, a clock-in would hold every command
    /// behind it for up to 8 min 15 s.
    func testAHelperThatDiesLeavingAChildOnItsOutputIsSettledAfterTheGrace() throws {
        var timings = HelperTimings.quick
        timings.clock = 10
        try startQueue(plan: ["die-leaving-child"], timings: timings)
        let clockIn = ask(.clockIn)
        // The grace is 1 s; the child holds stdout for 5, and the deadline is 10.
        wait(for: [clockIn], timeout: 4)

        XCTAssertEqual(outcome("clock-in"), .stateUnknown)
    }

    /// A helper whose output ends while it runs on is ended, and its command settles, state unknown, only once it has
    /// exited: the command waiting behind it goes to a fresh helper then, never beside it. Settled at the end of the
    /// output, the sync owed would read the timecard while the old helper might still land its click, and a second
    /// press could punch twice.
    func testAHelperWhoseOutputEndsWhileItRunsIsEndedAndItsCommandSettlesOnItsExit() throws {
        let read = timecard(in: "09:00", out: nil)
        // The fake closes its output and ignores terminate, so only the kill a second later ends it; by itself it would
        // run for 30 s.
        try startQueue(plan: ["hang-with-output-closed", ok(read)])
        let clockIn = ask(.clockIn)
        let sync = ask(.sync)
        wait(for: [clockIn], timeout: 5)
        let firstHelper = try XCTUnwrap(pidsRead().first)
        XCTAssertNotEqual(kill(firstHelper, 0), 0, "the clock-in settled while its helper still ran")
        wait(for: [sync], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .stateUnknown)
        XCTAssertEqual(outcome("sync"), .success(read))
        XCTAssertEqual(namesRead(), ["clock-in", "sync"])
        XCTAssertEqual(Set(pidsRead()).count, 2)
    }

    /// A clock command whose helper dies: its state is unknown, the next command, a sync, pays the sync owed (one sync
    /// is sent), and the punch is not sent again. Sent again, a punch that landed before the death is punched twice.
    func testAClockCommandWhoseHelperDiesIsStateUnknownAndTheNextSyncPaysTheSyncOwed() throws {
        let read = timecard(in: "09:00", out: nil)
        try startQueue(plan: ["die", ok(read)])
        let clockIn = ask(.clockIn)
        let sync = ask(.sync)
        wait(for: [clockIn, sync], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .stateUnknown)
        XCTAssertEqual(outcome("sync"), .success(read))
        XCTAssertEqual(namesRead(), ["clock-in", "sync"])
    }
}
