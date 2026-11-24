import XCTest
@testable import HelperClient

/// The unconfirmed-punch rule (requirement 8): after punch_unconfirmed a sync comes next, the punch is never sent
/// again, and that sync's answer decides what the punch's caller hears.
final class PunchTests: FakeDriverTestCase {
    /// The sync goes before a command already waiting, and the punch is not sent again. Sent again, a punch that had
    /// landed is punched twice; after the waiting command, the sync reads what that command changed.
    func testAnUnconfirmedPunchIsFollowedBySyncFirstAndNeverSentAgain() {
        startQueue(plan: [
            signIn, .answerAfter(0.5, .failed(.punchUnconfirmed, nil)),
            ok(timecard(in: "09:00", out: nil)),
            ok(timecard(in: "09:00", out: "18:00")),
        ])
        let clockIn = ask(.clockIn)
        let clockOut = ask(.clockOut)
        wait(for: [clockIn, clockOut], timeout: 5)

        XCTAssertEqual(namesSent(), ["authenticate", "clock-in", "sync", "clock-out"])
        XCTAssertEqual(outcomeOrder, ["clock-in", "clock-out"])
    }

    /// The sync shows the punch: the punch is a success, with that timecard. The user is not told a punch may have
    /// failed when the timecard shows it.
    func testASyncShowingThePunchMakesItASuccess() {
        let clockedOut = timecard(in: "09:00", out: "18:00")
        startQueue(plan: [signIn, failed(.punchUnconfirmed), ok(clockedOut)])
        let clockOut = ask(.clockOut)
        wait(for: [clockOut], timeout: 5)

        XCTAssertEqual(outcome("clock-out"), .success(clockedOut))
    }

    /// The sync doesn't show the punch: it is unconfirmed, carrying what the punch's own answer read after the punch and
    /// the sync's success with what it read. The user must hear it may or may not have landed: told it failed, they
    /// would punch again.
    func testASyncNotShowingThePunchLeavesItUnconfirmed() {
        let afterPunch = timecard(in: nil, out: nil, syncedAt: "2026-11-24T09:00:00.000Z")
        let synced = timecard(in: nil, out: nil, syncedAt: "2026-11-24T09:00:05.000Z")
        startQueue(plan: [signIn, failed(.punchUnconfirmed, afterPunch), ok(synced)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .punchUnconfirmed(afterPunch, followUpSync: .success(synced)))
    }

    /// The sync fails: the punch is unconfirmed, carrying the sync's own failure, so the app can say why it couldn't
    /// check.
    func testAFailedSyncLeavesThePunchUnconfirmedWithItsFailure() {
        startQueue(plan: [signIn, failed(.punchUnconfirmed), failed(.siteUnreachable)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .punchUnconfirmed(nil, followUpSync: .failed(.siteUnreachable, nil)))
    }
}
