import XCTest
@testable import AppCore
@testable import HelperClient

/// The site's reachability is set only from an outcome whose notice is CannotReachSite (requirement 7). Set from any
/// other failure, as 1.1.0's was, it marks a site that answered as down, and the punches stay disabled until a sync.
final class ReachabilityTests: XCTestCase {
    private let calendar = Timecards.tokyo

    func testReachabilityIsSetOnlyFromACannotReachSiteOutcome() {
        let wake = AppCommand.sync(.wake)
        for code in [HelperErrorCode.siteUnreachable, .notFound, .serverError, .timeout] {
            let first = wake.response(after: .failed(code, nil), retriesSoFar: 0, calendar: calendar)
            let last = wake.response(after: .failed(code, nil), retriesSoFar: 5, calendar: calendar)
            XCTAssertEqual(first.siteReachable, false, "\(code)")
            XCTAssertEqual(last.siteReachable, false, "\(code)")
        }
        let read = Timecards.timecard()
        XCTAssertEqual(
            AppCommand.clockIn.response(after: .failed(.timeout, read), retriesSoFar: 0, calendar: calendar)
                .siteReachable,
            false,
            "unreachable wins over a read from before the step that failed"
        )
        for outcome in [HelperOutcome.failed(.invalidCredentials, nil), .credentialsRequired, .stateUnknown, .cancelled] {
            XCTAssertNil(wake.response(after: outcome, retriesSoFar: 0, calendar: calendar).siteReachable, "\(outcome)")
        }
        XCTAssertEqual(wake.response(after: .success(read), retriesSoFar: 0, calendar: calendar).siteReachable, true)
        XCTAssertEqual(
            AppCommand.clockIn.response(after: .failed(.alreadyClockedIn, read), retriesSoFar: 0, calendar: calendar)
                .siteReachable,
            true
        )
    }

    /// After an unconfirmed punch, reachability is its follow-up sync's, the latest step. Taken from the punch's own
    /// read, from before that sync failed, it marks the site reachable, and the punches enabled, as it stops answering.
    func testAnUnconfirmedPunchsReachabilityIsItsFollowUpSyncs() {
        let own = Timecards.timecard(syncedAt: "2026-11-24T00:00:10.000Z")
        let followUp = Timecards.timecard(syncedAt: "2026-11-24T00:00:40.000Z")
        func reachability(after followUpSync: HelperOutcome) -> Bool? {
            let punch = HelperOutcome.punchUnconfirmed(own, followUpSync: followUpSync)
            return AppCommand.clockOut.response(after: punch, retriesSoFar: 0, calendar: calendar).siteReachable
        }
        XCTAssertEqual(reachability(after: .failed(.timeout, nil)), false, "its follow-up couldn't reach the site")
        XCTAssertEqual(reachability(after: .success(followUp)), true, "its follow-up read the timecard")
        XCTAssertNil(
            reachability(after: .failed(.unreadableTimecard, nil)),
            "its follow-up failed otherwise: unchanged, though the punch read one"
        )
    }
}
