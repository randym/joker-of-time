import XCTest
@testable import HelperClient

/// The outcome-to-notice mapping, one test per row of the remit's table (requirement 10). A wrong row shows the user the
/// wrong prompt: Settings opened over a site that is down, or "something went wrong" for a refusal they can act on.
final class NoticeTests: XCTestCase {
    func testRefusalsBeforeAnyClickAreTheirOwnPrompts() {
        XCTAssertEqual(HelperOutcome.failed(.alreadyClockedIn, nil).notice, .alreadyClockedIn)
        XCTAssertEqual(HelperOutcome.failed(.notClockedIn, nil).notice, .notClockedIn)
        XCTAssertEqual(HelperOutcome.failed(.alreadyClockedOut, nil).notice, .alreadyClockedOut)
    }

    func testARefusedAccountIsLoginFailedAndNoneStoredIsCredentialsRequired() {
        XCTAssertEqual(HelperOutcome.failed(.invalidCredentials, nil).notice, .loginFailed)
        XCTAssertEqual(HelperOutcome.credentialsRequired.notice, .credentialsRequired)
    }

    func testASiteNotReachedOrNotAnsweringIsCannotReachSite() {
        for code in [HelperErrorCode.siteUnreachable, .notFound, .serverError, .timeout] {
            XCTAssertEqual(HelperOutcome.failed(code, nil).notice, .cannotReachSite, "\(code)")
        }
    }

    func testNodeThatCannotStartIsNodeNotFound() {
        XCTAssertEqual(HelperOutcome.nodeNotFound.notice, .nodeNotFound)
    }

    func testEverythingUnexplainedIsSomethingWentWrong() {
        let unexplained: [HelperErrorCode] = [
            .unreadableTimecard, .invalidRequest, .unknown, .authenticationRequired, .punchUnconfirmed,
        ]
        for code in unexplained {
            XCTAssertEqual(HelperOutcome.failed(code, nil).notice, .somethingWentWrong, "\(code)")
        }
        XCTAssertEqual(HelperOutcome.stateUnknown.notice, .somethingWentWrong)
    }

    func testAnUnconfirmedPunchHasItsOwnNotice() {
        let unconfirmed = HelperOutcome.punchUnconfirmed(nil, followUpSync: .failed(.siteUnreachable, nil))
        XCTAssertEqual(unconfirmed.notice, .punchUnconfirmed)
    }

    func testADoneOrStoppedCommandNeedsNoNotice() {
        XCTAssertNil(HelperOutcome.success(nil).notice)
        XCTAssertNil(HelperOutcome.cancelled.notice)
    }
}
