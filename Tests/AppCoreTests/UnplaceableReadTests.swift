import XCTest
@testable import AppCore

/// A read the app can't place is answered as the contract's unreadable_timecard is, from a site that answered. Its
/// state isn't applied, so answered as a success it tells nobody that the menu still shows an older session than the
/// site's; and left as it was, a site marked down that has just answered keeps its punches disabled.
final class UnplaceableReadTests: XCTestCase {
    private let calendar = Timecards.tokyo
    private let unplaceable = Timecards.timecard(in: "9:05")

    func testASuccessWhoseReadCantBePlacedIsAnsweredAsAnUnreadableTimecardFromAReachableSite() {
        let answered = CommandResponse(
            siteReachable: true, retryDelay: nil, notice: .somethingWentWrong, state: nil, considersStartWork: false
        )
        for command in [AppCommand.sync(.wake), .sync(.manual)] {
            let response = command.response(after: .success(unplaceable), retriesSoFar: 0, calendar: calendar)
            XCTAssertEqual(response, answered, "\(command)")
        }
    }

    func testAnUnconfirmedPunchsFollowUpReadThatCantBePlacedIsNoTimecardInItsNotice() {
        let own = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:00:10.000Z")
        let response = AppCommand.clockOut.response(
            after: .punchUnconfirmed(own, followUpSync: .success(unplaceable)), retriesSoFar: 0, calendar: calendar
        )
        XCTAssertEqual(
            response,
            CommandResponse(
                siteReachable: true, retryDelay: nil, notice: .punchUnconfirmed(nil), state: nil,
                considersStartWork: false
            )
        )
    }

    func testAnUnconfirmedPunchsFailedFollowUpWhoseReadCantBePlacedIsNoTimecardInItsNotice() {
        let response = AppCommand.clockIn.response(
            after: .punchUnconfirmed(nil, followUpSync: .failed(.unknown, unplaceable)), retriesSoFar: 0, calendar: calendar
        )
        XCTAssertEqual(response.notice, .punchUnconfirmed(nil))
    }
}
