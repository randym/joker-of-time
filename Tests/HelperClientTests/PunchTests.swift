import XCTest
@testable import HelperClient

/// The unconfirmed-punch rule (requirement 8): after punch_unconfirmed a sync comes next, the punch is never sent
/// again, and that sync's answer decides what the punch's caller hears.
final class PunchTests: FakeHelperTestCase {
    /// The sync goes before a command already waiting, and the punch is not sent again. Sent again, a punch that had
    /// landed is punched twice; after the waiting command, the sync reads what that command changed.
    func testAnUnconfirmedPunchIsFollowedBySyncFirstAndNeverSentAgain() throws {
        try startQueue(plan: [
            "delay 0.5 " + failed(.punchUnconfirmed),
            ok(timecard(in: "09:00", out: nil)),
            ok(timecard(in: "09:00", out: "18:00")),
        ])
        let clockIn = ask(.clockIn)
        let clockOut = ask(.clockOut)
        wait(for: [clockIn, clockOut], timeout: 5)

        XCTAssertEqual(namesRead(), ["clock-in", "sync", "clock-out"])
        XCTAssertEqual(outcomeOrder, ["clock-in", "clock-out"])
    }

    /// The sync shows the punch: the punch is a success, with that timecard. The user is not told a punch may have
    /// failed when the timecard shows it.
    func testASyncShowingThePunchMakesItASuccess() throws {
        let clockedOut = timecard(in: "09:00", out: "18:00")
        try startQueue(plan: [failed(.punchUnconfirmed), ok(clockedOut)])
        let clockOut = ask(.clockOut)
        wait(for: [clockOut], timeout: 5)

        XCTAssertEqual(outcome("clock-out"), .success(clockedOut))
    }

    /// The sync doesn't show the punch: it is unconfirmed, carrying the sync's success and what it read. The user must
    /// hear it may or may not have landed: told it failed, they would punch again.
    func testASyncNotShowingThePunchLeavesItUnconfirmed() throws {
        let notClockedIn = timecard(in: nil, out: nil)
        try startQueue(plan: [failed(.punchUnconfirmed), ok(notClockedIn)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .punchUnconfirmed(followUpSync: .success(notClockedIn)))
    }

    /// The sync fails: the punch is unconfirmed, carrying the sync's own failure, so the app can say why it couldn't
    /// check.
    func testAFailedSyncLeavesThePunchUnconfirmedWithItsFailure() throws {
        try startQueue(plan: [failed(.punchUnconfirmed), failed(.siteUnreachable)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .punchUnconfirmed(followUpSync: .failed(.siteUnreachable, nil)))
    }
}
