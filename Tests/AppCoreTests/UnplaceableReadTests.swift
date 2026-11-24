import XCTest
@testable import AppCore

/// A read the app can't place is answered as the contract's unreadable_timecard is, from a site that answered. Its state
/// isn't applied, so answered as a success it tells nobody that the menu still shows an older session than the site's;
/// and left as it was, a site marked down that has just answered keeps its punches disabled.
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
}
