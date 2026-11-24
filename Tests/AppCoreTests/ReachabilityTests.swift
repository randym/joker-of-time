import XCTest
@testable import AppCore
@testable import HelperClient

/// The site's reachability is set only from an outcome whose notice is CannotReachSite (requirement 7). Set from any
/// other failure, as 1.1.0's was, it marks a site that answered as down, and the punches stay disabled until a sync.
final class ReachabilityTests: XCTestCase {
    func testReachabilityIsSetOnlyFromACannotReachSiteOutcome() {
        let wake = AppCommand.sync(.wake)
        for code in [HelperErrorCode.siteUnreachable, .notFound, .serverError, .timeout] {
            XCTAssertEqual(wake.response(after: .failed(code, nil), retriesSoFar: 0).siteReachable, false, "\(code)")
            XCTAssertEqual(wake.response(after: .failed(code, nil), retriesSoFar: 5).siteReachable, false, "\(code)")
        }
        let read = Timecards.timecard()
        XCTAssertEqual(
            AppCommand.clockIn.response(after: .failed(.timeout, read), retriesSoFar: 0).siteReachable, false,
            "unreachable wins over a read from before the step that failed"
        )
        for outcome in [HelperOutcome.failed(.invalidCredentials, nil), .credentialsRequired, .stateUnknown, .cancelled] {
            XCTAssertNil(wake.response(after: outcome, retriesSoFar: 0).siteReachable, "\(outcome)")
        }
        XCTAssertEqual(wake.response(after: .success(read), retriesSoFar: 0).siteReachable, true)
        XCTAssertEqual(
            AppCommand.clockIn.response(after: .failed(.alreadyClockedIn, read), retriesSoFar: 0).siteReachable, true
        )
        XCTAssertEqual(
            AppCommand.clockOut.response(after: .punchUnconfirmed(nil, followUpSync: .success(read)), retriesSoFar: 0)
                .siteReachable,
            true
        )
    }
}
