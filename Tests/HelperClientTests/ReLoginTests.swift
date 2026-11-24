import XCTest
@testable import HelperClient

/// The re-login rule (requirement 7): authentication_required is answered by signing in with the stored credentials
/// and sending the command once more.
final class ReLoginTests: FakeHelperTestCase {
    /// None stored: credentials required, and no authenticate is sent. The user is asked for their credentials
    /// (CredentialsRequired) instead of being told a sign-in failed.
    func testNoneStoredIsCredentialsRequiredAndSendsNoAuthenticate() throws {
        try startQueue(plan: [failed(.authenticationRequired)], credentials: { nil })
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)
        letRun(for: 0.3)

        XCTAssertEqual(outcome("clock-in"), .credentialsRequired)
        XCTAssertEqual(namesRead(), ["clock-in"])
    }

    /// The account refused: the command fails with invalid_credentials, LoginFailed, and is not sent again. The user
    /// is sent to fix the password, not told something went wrong.
    func testARefusedSignInFailsTheCommandWithInvalidCredentials() throws {
        try startQueue(plan: [failed(.authenticationRequired), failed(.invalidCredentials)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .failed(.invalidCredentials, nil))
        XCTAssertEqual(namesRead(), ["clock-in", "authenticate"])
    }

    /// A sign-in failing with another code, the site unreachable say, ends the command with that code: CannotReachSite,
    /// not LoginFailed, which would send the user to retype a good password.
    func testASignInFailingWithAnotherCodeEndsTheCommandWithThatCode() throws {
        try startQueue(plan: [failed(.authenticationRequired), failed(.siteUnreachable)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .failed(.siteUnreachable, nil))
        XCTAssertEqual(outcome("clock-in")?.notice, .cannotReachSite)
    }

    /// Signed in again: the command is sent once more and its answer is the command's. Without it, every expired
    /// session costs the user a second press.
    func testAnAcceptedSignInSendsTheCommandOnceMore() throws {
        let clockedIn = timecard(in: "09:00", out: nil)
        try startQueue(plan: [failed(.authenticationRequired), ok(), ok(clockedIn)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .success(clockedIn))
        XCTAssertEqual(namesRead(), ["clock-in", "authenticate", "clock-in"])
    }

    /// Asked to sign in again right after signing in: the command fails with authentication_required, and no second
    /// authenticate is sent. Retried, a helper that keeps asking would sign in for ever.
    func testAuthenticationRequiredAgainAfterASignInIsNotRetried() throws {
        try startQueue(plan: [failed(.authenticationRequired), ok(), failed(.authenticationRequired)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .failed(.authenticationRequired, nil))
        XCTAssertEqual(namesRead(), ["clock-in", "authenticate", "clock-in"])
    }
}
