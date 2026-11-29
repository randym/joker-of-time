import XCTest
@testable import AppCore
@testable import HelperClient

/// A joined turn is decided once, by its most demanding ask, and carried out once. The queue joins a sync asked while
/// one waits, and calls each ask's completion with the one outcome and the same callers: decided per ask, a manual Sync
/// joined to a wake tells the user and retries behind them too; carried out by each completion, two joined wakes arm
/// two retries and put up every prompt twice.
final class JoinedTurnTests: XCTestCase {
    private let calendar = Timecards.tokyo

    func testTheUsersOwnAskDecidesAJoinedTurnAndAJoinedWakesStartWorkStays() {
        let joined = [
            CommandAsk(number: 1, command: .sync(.wake), retriesSoFar: 0),
            CommandAsk(number: 2, command: .sync(.manual), retriesSoFar: 0),
        ]
        let transient = CommandAsk.response(to: joined, after: .failed(.timeout, nil), calendar: calendar)
        XCTAssertEqual(transient.notice, .cannotReachSite, "the user is told at once")
        XCTAssertNil(transient.retry, "and nothing is retried behind them")
        let refused = CommandAsk.response(to: joined, after: .credentialsRefused, calendar: calendar)
        XCTAssertEqual(refused.notice, .loginFailed, "a refusal is told to the user's own ask")
        let read = CommandAsk.response(to: joined, after: .success(Timecards.timecard()), calendar: calendar)
        XCTAssertTrue(read.considersStartWork, "the wake's Start Work")
    }

    func testOfTwoEqualAsksJoinedOnlyTheFirstCarriesTheTurnOut() {
        let first = CommandAsk(number: 1, command: .sync(.wake), retriesSoFar: 0)
        let second = CommandAsk(number: 2, command: .sync(.wake), retriesSoFar: 0)
        let joined = [first, second]
        XCTAssertTrue(first.isFirst(of: joined))
        XCTAssertFalse(second.isFirst(of: joined), "equal to the first but for its number")
        XCTAssertEqual(
            CommandAsk.response(to: joined, after: .failed(.timeout, nil), calendar: calendar).retry,
            CommandResponse.Retry(command: .sync(.wake), retriesSoFar: 1, delay: 1),
            "one retry"
        )
    }
}
