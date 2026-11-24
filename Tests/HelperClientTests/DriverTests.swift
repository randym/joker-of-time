import XCTest
@testable import HelperClient

/// The HTTP driver against the mock King of Time (requirement 23): each command over the wire, as the site answers.
final class DriverTests: RemoteEmulatorTestCase {
    /// A sync signs in to the admin form and reads today's row: the form found past the redirect to the login host, its
    /// cookie kept for that host, the 307 posted again to the host that opens the session, and the timecard reached by
    /// the menu's link. A hop missed, and every sync is signed out.
    func testASyncSignsInToTheAdminFormAndReadsTodaysRow() async throws {
        try mockState("timecard", "clocked-in", "09:00")
        let (driver, _) = driver()
        let signedIn = await driver.answer(.authenticate, with: Self.credentials)
        let synced = await driver.answer(.command(.sync), with: Self.credentials)

        XCTAssertEqual(signedIn, .ok(nil))
        guard case .ok(let timecard?) = synced else { return XCTFail("\(synced)") }
        XCTAssertEqual(timecard.clockedInAt, "09:00")
        XCTAssertNil(timecard.clockedOutAt)
        XCTAssertEqual(mockSaid("admin sign-in posted again accepted"), 1)
        XCTAssertEqual(mockSaid("admin timecard"), 1)
    }

    /// A password with reserved and non-ASCII characters signs in on the gateway and the admin form: both are posted
    /// form-encoded, and a byte encoded otherwise is a refused password, and a lockout.
    func testAPasswordWithReservedAndNonASCIICharactersSignsInOnBoth() async throws {
        let password = "p@ss w&rd=+%/日本"
        try mockState("password", password)
        let credentials = HelperCredentials(login: Self.credentials.login, password: password, browserID: "browser-5c1d")
        let (driver, _) = driver()
        let signedIn = await driver.answer(.authenticate, with: credentials)
        let synced = await driver.answer(.command(.sync), with: credentials)

        XCTAssertEqual(signedIn, .ok(nil))
        guard case .ok(_?) = synced else { return XCTFail("\(synced)") }
    }

    /// A clock-in is punched once, and confirmed by the timecard read after it.
    func testAClockInIsPunchedAndConfirmed() async throws {
        try mockState("timecard", "working-not-clocked-in")
        let (driver, _) = driver()
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.clockIn), with: Self.credentials)

        guard case .ok(let timecard?) = answer else { return XCTFail("\(answer)") }
        XCTAssertNotNil(timecard.clockedInAt)
        XCTAssertEqual(mockSaid("gateway punch"), 1)
    }

    /// A clock-in refused by the timecard sends no punch.
    func testARefusedClockInSendsNoPunch() async throws {
        try mockState("timecard", "clocked-in", "09:00")
        let (driver, _) = driver()
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.clockIn), with: Self.credentials)

        guard case .failed(.alreadyClockedIn, let timecard?) = answer else { return XCTFail("\(answer)") }
        XCTAssertEqual(timecard.clockedInAt, "09:00")
        XCTAssertEqual(mockSaid("gateway punch"), 0)
    }

    /// On a period's first day, a clock-out with no clock-in today reads yesterday from the previous period, by the
    /// page's own form, before the punch and after it: a shift open since yesterday is closed, and confirmed there.
    func testAClockOutOnAPeriodsFirstDayReadsYesterdayFromThePreviousPeriod() async throws {
        try mockState("timecard", "working-not-clocked-in")
        try mockState("yesterday", "22:00")
        try mockState("period", "begins-today")
        let (driver, _) = driver()
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.clockOut), with: Self.credentials)

        guard case .ok(_?) = answer else { return XCTFail("\(answer)") }
        XCTAssertEqual(mockSaid("admin previous period"), 2)
        XCTAssertEqual(mockSaid("gateway punch"), 1)
    }

    /// A recorder that asks of a punch a password or a photo gets no punch.
    func testARecorderAskingWhatTheAppCantGiveGetsNoPunch() async throws {
        for fault in ["recorder-needs-password", "recorder-needs-camera"] {
            try mockState("timecard", "working-not-clocked-in")
            try mockState("fault", fault)
            let (driver, _) = driver()
            _ = await driver.answer(.authenticate, with: Self.credentials)
            let answer = await driver.answer(.command(.clockIn), with: Self.credentials)

            guard case .failed(.unknown, _?) = answer else { return XCTFail("\(fault): \(answer)") }
        }
        XCTAssertEqual(mockSaid("gateway punch"), 0)
    }

    /// A punch sent and never answered is punch_unconfirmed, with no timecard: it may have landed.
    func testAHeldPunchIsUnconfirmed() async throws {
        try mockState("timecard", "working-not-clocked-in")
        try mockState("fault", "punch-held")
        let (driver, _) = driver(bound: 2)
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.clockIn), with: Self.credentials)

        XCTAssertEqual(answer, .failed(.punchUnconfirmed, nil))
    }

    /// Each signed-out shape before the command's own sign-in post (requirement 15): the session-expired page at the
    /// admin address, in the English the driver asks for, is a sign-in asked; the admin form refusing the credentials is
    /// a refusal, after one post of the password.
    func testEachSignedOutShape() async throws {
        let shapes: [(String, HelperErrorCode)] = [
            ("admin-door-expired", .authenticationRequired), ("admin-sign-in-refused", .invalidCredentials),
        ]
        for (fault, code) in shapes {
            try mockState("fault", fault)
            let (driver, _) = driver()
            _ = await driver.answer(.authenticate, with: Self.credentials)
            let answer = await driver.answer(.command(.sync), with: Self.credentials)

            XCTAssertEqual(answer, .failed(code, nil), fault)
        }
        XCTAssertEqual(mockSaid("admin sign-in refused"), 1, "the password posted to the refusing form once")
    }

    /// The admin side signed out after the command's own sign-in post (its session-expired page, or its sign-in form,
    /// where the timecard is expected) ends the command unknown, and the recorder's session stays: a sign-in asked would
    /// sign in again and send the command again, the password posted to the admin form a second time in it, and the
    /// form locks an account after failures.
    func testAnAdminPageSignedOutAfterTheSignInPostEndsTheCommandUnknown() throws {
        let queue = HelperQueue<String>(site: site, credentials: { Self.credentials }, log: { _, _ in }, onEvent: { _ in })
        defer { queue.stop() }
        guard case .success? = outcome(of: .sync, on: queue) else { return XCTFail("the first sync") }
        for fault in ["admin-page-expired", "admin-form-served-back"] {
            try mockState("fault", fault)
            XCTAssertEqual(outcome(of: .sync, on: queue), .failed(.unknown, nil), fault)
        }

        XCTAssertEqual(mockSaid("admin sign-in accepted"), 3, "the admin form posted once a command")
        XCTAssertEqual(mockSaid("gateway sign-in"), 1, "the recorder's sign-in kept")
    }

    /// Each HTTP failure's code (requirement 16): no connection, a request past its bound, a 404, and a 429 to the admin
    /// sign-in, unknown after its one post. Answered server_error, the throttled sign-in is retried by the app's
    /// background syncs, each retry posting the password again.
    func testEachHTTPFailuresCode() async throws {
        let nowhere = try SiteAddresses(
            recorder: URL(string: "http://127.0.0.1:1/recorder/")!, admin: URL(string: "http://127.0.0.1:1/admin")!,
            login: URL(string: "http://localhost:1/admin")!
        )
        let unreachable = await HTTPSiteDriver(site: nowhere, bound: 5, log: { _, _ in }).answer(.authenticate, with: Self.credentials)
        XCTAssertEqual(unreachable, .failed(.siteUnreachable, nil))

        let faults: [(String, HelperErrorCode, TimeInterval)] = [
            ("admin-timecard-held", .timeout, 1), ("admin-timecard-404", .notFound, 5), ("admin-sign-in-throttled", .unknown, 5),
        ]
        for (fault, code, bound) in faults {
            try mockState("fault", fault)
            let (driver, _) = driver(bound: bound)
            _ = await driver.answer(.authenticate, with: Self.credentials)
            let answer = await driver.answer(.command(.sync), with: Self.credentials)

            XCTAssertEqual(answer, .failed(code, nil), fault)
        }
        XCTAssertEqual(mockSaid("admin sign-in throttled"), 1, "the throttled sign-in posted once")
    }

    /// A redirect to, or a form posting to, a host the site was not configured with is refused before anything is sent
    /// there, https as it is: the password, the cookies and the session would cross to it.
    func testARedirectOrFormActionToAHostNotConfiguredIsRefusedBeforeASend() async throws {
        for fault in ["admin-redirect-foreign", "admin-form-action-foreign"] {
            try mockState("fault", fault)
            let (driver, _) = driver()
            _ = await driver.answer(.authenticate, with: Self.credentials)
            let answer = await driver.answer(.command(.sync), with: Self.credentials)

            XCTAssertEqual(answer, .failed(.unknown, nil), fault)
        }
        XCTAssertEqual(mockSaid("admin sign-in accepted") + mockSaid("admin sign-in refused"), 0)
    }

    /// A redirect answering the punch is not followed: a 307 would post the punch again, and a punch is never resent
    /// (requirement 9). It may have landed: punch_unconfirmed.
    func testARedirectAnsweringThePunchIsNotFollowed() async throws {
        try mockState("timecard", "working-not-clocked-in")
        try mockState("fault", "punch-redirected")
        let (driver, _) = driver()
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.clockIn), with: Self.credentials)

        XCTAssertEqual(answer, .failed(.punchUnconfirmed, nil))
        XCTAssertEqual(mockSaid("gateway punch (redirected)"), 1)
    }

    /// An answer whose body runs past the cap is an unexpected answer at its step, the rest never read: unbounded, a
    /// body is held whole in memory, then copied and parsed whole.
    func testABodyPastTheCapIsAnUnexpectedAnswer() async throws {
        try mockState("fault", "admin-timecard-oversized", String(SiteConnection.bodyCap + 1))
        let (driver, _) = driver()
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.sync), with: Self.credentials)

        XCTAssertEqual(answer, .failed(.unknown, nil))
    }

    /// A clock-in past its deadline sends no punch: the queue cancels its Task, and a cancelled one sends nothing more.
    /// The held timecard is served once the deadline has passed, so a command still running would go on to its punch.
    func testAClockInPastItsDeadlineSendsNoPunch() throws {
        try mockState("timecard", "working-not-clocked-in")
        try mockState("fault", "admin-timecard-held")
        let queue = HelperQueue<String>(
            site: site, timings: HelperTimings(httpRequest: 30, authenticate: 5, sync: 5, clock: 1.5),
            credentials: { Self.credentials }, log: { _, _ in }, onEvent: { _ in }
        )
        defer { queue.stop() }
        let heard = outcome(of: .clockIn, on: queue)
        try mockState("fault", "none")
        let released = expectation(description: "the timecard released, and nothing sent after it")
        released.isInverted = true
        wait(for: [released], timeout: 2)

        XCTAssertEqual(heard, .stateUnknown)
        XCTAssertEqual(mockSaid("gateway punch"), 0)
    }
}
