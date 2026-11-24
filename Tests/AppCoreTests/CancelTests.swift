import XCTest
@testable import AppCore

/// A cancelled command gets nothing at all (requirement 3d). A cancel follows only a stop the app asked for itself;
/// a notice, a retry or a recorded fact from it would answer a question nobody asked.
final class CancelTests: XCTestCase {
    func testACancelledCommandGetsNothingAtAll() {
        let nothing = CommandResponse(
            siteReachable: nil, retryDelay: nil, notice: nil, state: nil, considersStartWork: false
        )
        for command in SyncSource.allCases.map(AppCommand.sync) + [.clockIn, .clockOut] {
            let response = command.response(after: .cancelled, retriesSoFar: 0, calendar: Timecards.tokyo)
            XCTAssertEqual(response, nothing, "\(command)")
        }
    }
}
