import XCTest
@testable import AppCore

/// Session state is applied from the contract's timecard (requirement 2). A clock-in placed on today instead of the
/// timecard's date moves the stop-work prompt by a day; a time the app can't place, applied anyway, shows a session
/// nobody worked.
final class SessionStateTests: XCTestCase {
    private let calendar = Timecards.tokyo

    func testSessionStateIsAppliedFromTheContractsTimecard() {
        let working = SessionState(Timecards.timecard(in: "09:05"), calendar: calendar)
        XCTAssertEqual(working?.clockedInAt, Timecards.at(24, 9, 5))
        XCTAssertEqual(working?.isWorking, true)
        let carriedOver = SessionState(Timecards.timecard(date: "2026-11-23", in: "22:10"), calendar: calendar)
        XCTAssertEqual(carriedOver?.clockedInAt, Timecards.at(23, 22, 10))
        let done = SessionState(Timecards.timecard(in: "09:00", out: "18:00"), calendar: calendar)
        XCTAssertEqual(done?.isDoneForTheDay, true)
        XCTAssertEqual(done?.isWorking, false)
        let idle = SessionState(Timecards.timecard(), calendar: calendar)
        XCTAssertEqual(idle?.isWorking, false)
        XCTAssertEqual(idle?.isDoneForTheDay, false)
        XCTAssertEqual(SessionState(Timecards.timecard(isWorkingDay: false), calendar: calendar)?.isWorkingDay, false)
        for unreadable in ["9:05", "09:5", "09:60", "ab:cd", "", "09:05:00", "+9:05"] {
            XCTAssertNil(SessionState(Timecards.timecard(in: unreadable), calendar: calendar), unreadable)
        }
        for unreadable in ["2026-02-30", "2026-11-4", "20261124"] {
            XCTAssertNil(SessionState(Timecards.timecard(date: unreadable), calendar: calendar), unreadable)
        }
    }

    /// The state to apply comes in the response, placed once from the latest read: for an unconfirmed punch, its
    /// follow-up sync's. Placed from the punch's own read instead, the menu shows the session as it was before that sync.
    func testTheResponseCarriesTheStatePlacedFromTheLatestRead() {
        let read = Timecards.timecard(in: "09:05")
        XCTAssertEqual(
            AppCommand.sync(.wake).response(after: .success(read), retriesSoFar: 0, calendar: calendar).state,
            SessionState(read, calendar: calendar)
        )
        let own = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:00:10.000Z")
        let followUp = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:00:40.000Z")
        XCTAssertEqual(
            AppCommand.clockOut.response(
                after: .punchUnconfirmed(own, followUpSync: .success(followUp)), retriesSoFar: 0, calendar: calendar
            ).state,
            SessionState(followUp, calendar: calendar)
        )
    }

    func testHoursFrom24To47AreTheNextDaysAndFrom48AreNotPlaced() {
        let lastPlaced = SessionState(Timecards.timecard(in: "09:00", out: "47:59"), calendar: calendar)
        XCTAssertEqual(lastPlaced?.clockedOutAt, Timecards.at(25, 23, 59))
        XCTAssertNil(SessionState(Timecards.timecard(in: "09:00", out: "48:00"), calendar: calendar))
    }
}
