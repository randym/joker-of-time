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

    func testHoursFrom24To47AreTheNextDaysAndFrom48AreNotPlaced() {
        let lastPlaced = SessionState(Timecards.timecard(in: "09:00", out: "47:59"), calendar: calendar)
        XCTAssertEqual(lastPlaced?.clockedOutAt, Timecards.at(25, 23, 59))
        XCTAssertNil(SessionState(Timecards.timecard(in: "09:00", out: "48:00"), calendar: calendar))
    }
}
