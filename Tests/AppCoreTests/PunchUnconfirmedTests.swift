import XCTest
@testable import AppCore

/// An unconfirmed punch's notice carries its follow-up sync's timecard (requirement 3c). That is the latest read the
/// queue has; the punch's own, from just after the click, is older, and shown in its place it tells the user less.
final class PunchUnconfirmedTests: XCTestCase {
    private let calendar = Timecards.tokyo

    func testAnUnconfirmedPunchsNoticeCarriesItsFollowUpSyncsTimecard() {
        let own = Timecards.timecard(syncedAt: "2026-11-24T00:00:10.000Z")
        let followUp = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T00:00:40.000Z")
        XCTAssertEqual(
            AppCommand.clockIn.response(
                after: .punchUnconfirmed(own, followUpSync: .success(followUp)), retriesSoFar: 0, calendar: calendar
            ).notice,
            .punchUnconfirmed(followUp)
        )
        XCTAssertEqual(
            AppCommand.clockIn.response(
                after: .punchUnconfirmed(own, followUpSync: .failed(.timeout, nil)), retriesSoFar: 0, calendar: calendar
            ).notice,
            .punchUnconfirmed(nil)
        )
    }
}
