import XCTest
@testable import AppCore

/// A success whose read the app can't place is answered as the contract's unreadable_timecard is. Its state isn't
/// applied, so answered as a success it tells nobody that the menu still shows an older session than the site's.
final class UnplaceableReadTests: XCTestCase {
    func testASuccessWhoseReadCantBePlacedIsAnsweredAsAnUnreadableTimecard() {
        let calendar = Timecards.tokyo
        let unplaceable = Timecards.timecard(in: "9:05")
        for command in [AppCommand.sync(.wake), .sync(.manual)] {
            let response = command.response(after: .success(unplaceable), retriesSoFar: 0, calendar: calendar)
            XCTAssertEqual(
                response,
                command.response(after: .failed(.unreadableTimecard, nil), retriesSoFar: 0, calendar: calendar),
                "\(command)"
            )
            XCTAssertEqual(response.notice, .somethingWentWrong, "\(command)")
        }
    }
}
