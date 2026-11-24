import XCTest
@testable import HelperClient

/// The sign-in rule (requirement 7): a command asked to sign in gets one sign-in of its own, with the credentials its
/// turn read from the store.
final class ReLoginTests: FakeDriverTestCase {
    /// None stored: credentials required, and nothing is sent. The user is asked for their credentials
    /// (CredentialsRequired) instead of being told a sign-in failed.
    func testNoneStoredIsCredentialsRequiredAndSendsNothing() {
        startQueue(plan: [], credentials: { nil })
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)
        letRun(for: 0.3)

        XCTAssertEqual(outcome("clock-in"), .credentialsRequired)
        XCTAssertEqual(namesSent(), [])
    }

    /// The account refused: the command fails with invalid_credentials, LoginFailed, and is not sent. The user is sent
    /// to fix the password, not told something went wrong.
    func testARefusedSignInFailsTheCommandWithInvalidCredentials() {
        startQueue(plan: [failed(.invalidCredentials)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .failed(.invalidCredentials, nil))
        XCTAssertEqual(namesSent(), ["authenticate"])
    }

    /// A sign-in failing with another code, the site unreachable say, ends the command with that code: CannotReachSite,
    /// not LoginFailed, which would send the user to retype a good password.
    func testASignInFailingWithAnotherCodeEndsTheCommandWithThatCode() {
        startQueue(plan: [failed(.siteUnreachable)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .failed(.siteUnreachable, nil))
        XCTAssertEqual(outcome("clock-in")?.notice, .cannotReachSite)
    }

    /// Signed in again: the command is sent once more and its answer is the command's. Without it, every expired
    /// session costs the user a second press.
    func testAnAcceptedSignInSendsTheCommandOnceMore() {
        let clockedIn = timecard(in: "09:00", out: nil)
        startQueue(plan: [signIn, ok(), failed(.authenticationRequired), ok(), ok(clockedIn)])
        let sync = ask(.sync)
        let clockIn = ask(.clockIn)
        wait(for: [sync, clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .success(clockedIn))
        XCTAssertEqual(namesSent(), ["authenticate", "sync", "clock-in", "authenticate", "clock-in"])
    }

    /// Asked to sign in again after the turn's own sign-in: the command fails with authentication_required, and no
    /// second sign-in is sent. Retried, a site that keeps asking would have it sign in for ever.
    func testAuthenticationRequiredAgainAfterASignInIsNotRetried() {
        startQueue(plan: [signIn, ok(), failed(.authenticationRequired), ok(), failed(.authenticationRequired)])
        let sync = ask(.sync)
        let clockIn = ask(.clockIn)
        wait(for: [sync, clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .failed(.authenticationRequired, nil))
        XCTAssertEqual(namesSent(), ["authenticate", "sync", "clock-in", "authenticate", "clock-in"])
    }

    /// A turn reads the store once, and every request carries the credentials: the command, its sign-in and the command
    /// again. Every command signs in to the timecard and a punch sends the browser id, so a request without them can't
    /// be carried out; read per request, the keychain could ask the user more than once a command.
    func testATurnReadsTheStoreOnceAndEveryRequestCarriesTheCredentials() {
        startQueue(plan: [signIn, ok(), failed(.authenticationRequired), ok(), ok()])
        let sync = ask(.sync)
        let clockIn = ask(.clockIn)
        wait(for: [sync, clockIn], timeout: 5)

        XCTAssertEqual(namesSent(), ["authenticate", "sync", "clock-in", "authenticate", "clock-in"])
        XCTAssertEqual(storeReads, 2)
        let stored = FakeDriverTestCase.storedCredentials
        for request in requests {
            XCTAssertEqual(request.credentials.login, stored.login, request.name.rawValue)
            XCTAssertEqual(request.credentials.password, stored.password, request.name.rawValue)
            XCTAssertEqual(request.credentials.browserID, stored.browserID, request.name.rawValue)
        }
    }
}
