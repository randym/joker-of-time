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

    /// Asked to sign in again right after signing in, by the same helper: the command fails with
    /// authentication_required, and no second authenticate is sent. Retried, a helper that keeps asking would sign in
    /// for ever.
    func testAuthenticationRequiredAgainAfterASignInIsNotRetried() throws {
        try startQueue(plan: [failed(.authenticationRequired), ok(), failed(.authenticationRequired)])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .failed(.authenticationRequired, nil))
        XCTAssertEqual(namesRead(), ["clock-in", "authenticate", "clock-in"])
    }

    /// The command sent again after a sign-in goes to a fresh helper, the signed-in one gone: that helper asks to sign
    /// in, gets a sign-in of its own, and the command succeeds. Held to the first helper's sign-in, the ask would end
    /// the command as a repeated one, and the user told something went wrong over a session the fresh helper never had.
    func testACommandSentAgainToAFreshHelperSignsInThereToo() throws {
        let clockedIn = timecard(in: "09:00", out: nil)
        // The first fake closes its input before it answers the sign-in, so the command sent again can only reach a
        // fresh one.
        try startQueue(plan: [
            failed(.authenticationRequired), "last " + ok(),
            failed(.authenticationRequired), ok(), ok(clockedIn),
        ])
        let clockIn = ask(.clockIn)
        wait(for: [clockIn], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .success(clockedIn))
        XCTAssertEqual(namesRead(), ["clock-in", "authenticate", "clock-in", "authenticate", "clock-in"])
        XCTAssertEqual(Set(pidsRead()).count, 2)
    }

    /// A command signs in at most twice: its own re-login, and one more on the fresh helper it had to go to. A third
    /// helper asking fails the command, and the command behind it runs. Unbounded, helpers that die after each sign-in
    /// start a helper and a browser per sign-in, and the command, and every one behind it, never ends.
    func testACommandSignsInAtMostTwice() throws {
        let clockedIn = timecard(in: "09:00", out: nil)
        // Each fake closes its input before it answers its sign-in: the command sent again reaches a fresh one.
        try startQueue(plan: [
            failed(.authenticationRequired), "last " + ok(),
            failed(.authenticationRequired), "last " + ok(),
            failed(.authenticationRequired), ok(clockedIn),
        ])
        let clockIn = ask(.clockIn)
        let sync = ask(.sync)
        wait(for: [clockIn, sync], timeout: 5)

        XCTAssertEqual(outcome("clock-in"), .failed(.authenticationRequired, nil))
        XCTAssertEqual(outcome("sync"), .success(clockedIn))
        XCTAssertEqual(namesRead(), ["clock-in", "authenticate", "clock-in", "authenticate", "clock-in", "sync"])
        XCTAssertEqual(Set(pidsRead()).count, 3)
    }
}
