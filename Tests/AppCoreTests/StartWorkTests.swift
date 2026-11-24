import XCTest
@testable import AppCore

/// Start Work is offered after a background sync, when not clocked in on a working day (the remit's Rulings, 1.1.0).
/// Offered after the user's own Sync, it interrupts a user who only wanted to look; offered once clocked in or on a
/// day off, it asks for a punch nobody owes.
final class StartWorkTests: XCTestCase {
    func testStartWorkIsConsideredAfterABackgroundSyncAndOfferedOnlyWhenNotClockedInOnAWorkingDay() {
        let read = Timecards.timecard()
        for source in [SyncSource.startup, .wake, .network, .settingsClose] {
            XCTAssertTrue(AppCommand.sync(source).response(after: .success(read), retriesSoFar: 0).considersStartWork)
        }
        for command in [AppCommand.sync(.manual), .sync(.stopWork), .clockIn, .clockOut] {
            XCTAssertFalse(command.response(after: .success(read), retriesSoFar: 0).considersStartWork, "\(command)")
        }
        XCTAssertFalse(AppCommand.sync(.wake).response(after: .failed(.timeout, nil), retriesSoFar: 5).considersStartWork)

        let calendar = Timecards.tokyo
        XCTAssertEqual(SessionState(read, calendar: calendar)?.offersStartWork, true)
        XCTAssertEqual(SessionState(Timecards.timecard(in: "09:00"), calendar: calendar)?.offersStartWork, false)
        XCTAssertEqual(
            SessionState(Timecards.timecard(in: "09:00", out: "18:00"), calendar: calendar)?.offersStartWork, false
        )
        XCTAssertEqual(SessionState(Timecards.timecard(isWorkingDay: false), calendar: calendar)?.offersStartWork, false)
    }
}
