import XCTest
@testable import HelperClient

/// The session (the authentication ruling): whether the site has the queue signed in, and whether it refused the
/// credentials, is passed by every command before the store is read or anything is sent.
final class SessionTests: FakeDriverTestCase {
    /// After a refused sign-in, the next command ends at once as refused, with nothing sent and nothing read from the
    /// store. Posted again, a refused password can lock the account, and every background sync would post it.
    func testARefusedSignInEndsTheNextCommandWithNothingSentOrRead() {
        startQueue(plan: [failed(.invalidCredentials)])
        let refused = ask(.sync)
        wait(for: [refused], timeout: 5)
        let next = ask(.clockIn)
        wait(for: [next], timeout: 5)

        XCTAssertEqual(outcome("sync"), .failed(.invalidCredentials, nil))
        XCTAssertEqual(outcome("clock-in"), .credentialsRefused)
        XCTAssertEqual(namesSent(), ["authenticate"])
        XCTAssertEqual(storeReads, 1)
    }

    /// The admin form refusing the credentials inside a command does the same: it is the account's sign-in too, and it
    /// is the form that throttles.
    func testARefusedAdminFormInsideACommandEndsTheNextCommandWithNothingSentOrRead() {
        startQueue(plan: [signIn, failed(.invalidCredentials)])
        let refused = ask(.sync)
        wait(for: [refused], timeout: 5)
        let next = ask(.clockIn)
        wait(for: [next], timeout: 5)

        XCTAssertEqual(outcome("sync"), .failed(.invalidCredentials, nil))
        XCTAssertEqual(outcome("clock-in"), .credentialsRefused)
        XCTAssertEqual(namesSent(), ["authenticate", "sync"])
        XCTAssertEqual(storeReads, 1)
    }

    /// stop() lifts a refusal: the next command reads the store and signs in. The app stops the queue when the
    /// credentials are saved or cleared, and saving them is the user's way to try again.
    func testStopLiftsARefusal() {
        startQueue(plan: [failed(.invalidCredentials), signIn, ok()])
        let refused = ask(.sync, as: "refused")
        wait(for: [refused], timeout: 5)
        queue.stop()
        let afterStop = ask(.sync, as: "after the stop")
        wait(for: [afterStop], timeout: 5)

        XCTAssertEqual(outcome("after the stop"), .success(nil))
        XCTAssertEqual(namesSent(), ["authenticate", "authenticate", "sync"])
    }

    /// A first command signs in before it is sent. Sent first, a command would only learn that the session is signed
    /// out, and every launch would pay a request for it.
    func testAFirstCommandSignsInBeforeItIsSent() {
        startQueue(plan: [signIn, ok()])
        let sync = ask(.sync)
        wait(for: [sync], timeout: 5)

        XCTAssertEqual(outcome("sync"), .success(nil))
        XCTAssertEqual(namesSent(), ["authenticate", "sync"])
    }

    /// A refusal answered after stop() doesn't hold the next command back: it was of the credentials the stop came to
    /// replace, on the driver it dropped. Taken, credentials just saved would never be tried.
    func testARefusalAnsweredAfterAStopDoesNotHoldTheNextCommandBack() {
        startQueue(plan: [.answerAfter(0.5, .failed(.invalidCredentials, nil)), signIn, ok()])
        let stopped = ask(.sync, as: "stopped")
        XCTAssertTrue(waitUntil(seconds: 5) { requests.count == 1 }, "the sign-in was not sent")
        queue.stop()
        let afterStop = ask(.sync, as: "after the stop")
        wait(for: [stopped, afterStop], timeout: 5)

        XCTAssertEqual(outcome("stopped"), .cancelled)
        XCTAssertEqual(outcome("after the stop"), .success(nil))
        XCTAssertEqual(namesSent(), ["authenticate", "authenticate", "sync"])
        XCTAssertEqual(driversUsed(), [1, 2, 2])
    }

    /// A command's refusal answered after stop() is heard as cancelled, as a sign-in's is, and the next command signs
    /// in: the admin form refused the credentials the stop came to replace. Heard as refused, it would show LoginFailed
    /// to the user who has just saved good ones.
    func testACommandsRefusalAnsweredAfterAStopIsHeardAsCancelled() {
        startQueue(plan: [signIn, .answerAfter(0.5, .failed(.invalidCredentials, nil)), signIn, ok()])
        let stopped = ask(.sync, as: "stopped")
        XCTAssertTrue(waitUntil(seconds: 5) { requests.count == 2 }, "the sync was not sent")
        queue.stop()
        let afterStop = ask(.sync, as: "after the stop")
        wait(for: [stopped, afterStop], timeout: 5)

        XCTAssertEqual(outcome("stopped"), .cancelled)
        XCTAssertEqual(outcome("after the stop"), .success(nil))
        XCTAssertEqual(namesSent(), ["authenticate", "sync", "authenticate", "sync"])
    }
}
