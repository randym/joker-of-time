import XCTest
@testable import AppCore
@testable import HelperClient

/// Background syncs retry transient answers on 1.1.0's schedule and tell nobody until the last (requirement 8a). A
/// notice at every attempt puts up CannotReachSite six times in twelve seconds after a wake; a punch retried could
/// punch twice.
final class RetryTests: XCTestCase {
    private let calendar = Timecards.tokyo

    func testBackgroundSyncsRetryTransientAnswersOnTheScheduleAndNothingElseRetries() {
        for source in [SyncSource.startup, .wake, .network, .settingsClose] {
            for code in [HelperErrorCode.siteUnreachable, .serverError, .timeout] {
                let sync = AppCommand.sync(source)
                let retried = (0..<5).map {
                    sync.response(after: .failed(code, nil), retriesSoFar: $0, calendar: calendar)
                }
                XCTAssertEqual(retried.map(\.retry?.delay), [1, 1, 2, 3, 5], "\(source) \(code)")
                XCTAssertEqual(retried.map(\.retry?.retriesSoFar), [1, 2, 3, 4, 5], "\(source) \(code)")
                XCTAssertEqual(retried.map(\.notice), [nil, nil, nil, nil, nil], "\(source) \(code)")
                let last = sync.response(after: .failed(code, nil), retriesSoFar: 5, calendar: calendar)
                XCTAssertNil(last.retry, "\(source) \(code)")
                XCTAssertEqual(last.notice, .cannotReachSite, "\(source) \(code)")
            }
        }
        for command in [AppCommand.sync(.manual), .sync(.stopWork), .clockIn, .clockOut] {
            let response = command.response(after: .failed(.timeout, nil), retriesSoFar: 0, calendar: calendar)
            XCTAssertNil(response.retry, "\(command)")
            XCTAssertEqual(response.notice, .cannotReachSite, "\(command)")
        }
        let unconfirmed = HelperOutcome.punchUnconfirmed(nil, followUpSync: .failed(.timeout, nil))
        XCTAssertNil(AppCommand.clockIn.response(after: unconfirmed, retriesSoFar: 0, calendar: calendar).retry)
        for outcome in [HelperOutcome.failed(.notFound, nil), .failed(.unreadableTimecard, nil), .failed(.unknown, nil), .stateUnknown] {
            let response = AppCommand.sync(.wake).response(after: outcome, retriesSoFar: 0, calendar: calendar)
            XCTAssertNil(response.retry, "\(outcome)")
        }
    }
}
