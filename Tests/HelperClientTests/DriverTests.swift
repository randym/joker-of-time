import XCTest
@testable import HelperClient

/// The HTTP driver against the mock King of Time: each command over the wire, as the site answers.
final class DriverTests: RemoteEmulatorTestCase {
    /// A sync signs in to the admin form and reads today's row on the page the sign-in lands on: the form found past
    /// the redirect to the login host, its cookie kept for that host, the 307 posted again to the host that opens the
    /// session, and the refresh that answer leads on by followed to the timecard; nothing more is asked for. A hop
    /// missed, and no sync reads the timecard.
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
        XCTAssertEqual(mockSaid("admin timecard again"), 0)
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

    /// A clock-in is punched once, and confirmed by the timecard read after it at the address the sign-in's refresh led
    /// to, the site's own: the mock serves the timecard again nowhere else, the 307's address included.
    func testAClockInIsPunchedAndConfirmed() async throws {
        try mockState("timecard", "working-not-clocked-in")
        let (driver, _) = driver()
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.clockIn), with: Self.credentials)

        guard case .ok(let timecard?) = answer else { return XCTFail("\(answer)") }
        XCTAssertNotNil(timecard.clockedInAt)
        XCTAssertEqual(mockSaid("gateway punch"), 1)
        XCTAssertEqual(mockSaid("admin timecard again"), 1)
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

    /// A punch sent and never answered is punch_unconfirmed, with no timecard: it may have landed.
    func testAHeldPunchIsUnconfirmed() async throws {
        try mockState("timecard", "working-not-clocked-in")
        try mockState("fault", "punch-held")
        let (driver, _) = driver(bound: 2)
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.clockIn), with: Self.credentials)

        XCTAssertEqual(answer, .failed(.punchUnconfirmed, nil))
    }

    /// Each signed-out shape before the command's own sign-in post: the session-expired page at the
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

    /// The admin side signed out after the command's own sign-in post ends the command unknown, and the recorder's
    /// session stays: its session-expired page or its sign-in form where the sign-in lands, or its sign-in form where
    /// the previous period is read. A sign-in asked would sign in again and send the command again, the password posted
    /// to the admin form a second time in it, and the form locks an account after failures; a refusal would tell the
    /// user a password the site took is wrong, and send nothing until they reset it. Each page is kept, as every
    /// unknown end's is: what the site served there is the only record of why.
    func testAnAdminPageSignedOutAfterTheSignInPostEndsTheCommandUnknown() throws {
        try mockState("timecard", "working-not-clocked-in")
        try mockState("yesterday", "22:00")
        try mockState("period", "begins-today")
        let logged = Lines()
        let queue = HelperQueue<String>(
            site: site, unrecognisedAnswerFile: Self.unrecognisedAnswerFile, credentials: { .stored(Self.credentials) },
            log: { _, line in logged.append(line) }, onEvent: { _ in }
        )
        defer { queue.stop() }
        let kept = { logged.all.filter { $0.hasPrefix("the admin answer not read is kept in ") }.count }
        guard case .success? = outcome(of: .sync, on: queue) else { return XCTFail("the first sync") }
        try mockState("fault", "admin-page-expired")
        XCTAssertEqual(outcome(of: .sync, on: queue), .failed(.unknown, nil), "the session-expired page at the landing")
        XCTAssertEqual(kept(), 1, "the session-expired page at the landing kept")
        try mockState("fault", "admin-page-sign-in-form")
        XCTAssertEqual(outcome(of: .sync, on: queue), .failed(.unknown, nil), "the sign-in form at the landing")
        XCTAssertEqual(kept(), 2, "the sign-in form at the landing kept")
        try mockState("fault", "admin-form-served-back")
        let clockOut = outcome(of: .clockOut, on: queue)
        XCTAssertEqual(kept(), 3, "the sign-in form at the previous period kept")

        guard case .failed(.unknown, _)? = clockOut else {
            return XCTFail("the sign-in form at the previous period: \(String(describing: clockOut))")
        }
        XCTAssertEqual(mockSaid("admin previous period (admin-form-served-back)"), 1)
        XCTAssertEqual(mockSaid("gateway punch"), 0)
        XCTAssertEqual(mockSaid("admin sign-in accepted"), 4, "the admin form posted once a command")
        XCTAssertEqual(mockSaid("gateway sign-in"), 1, "the recorder's sign-in kept")
    }

    /// Each HTTP failure's code: no connection, a request past its bound, a 404, and a 429 to the admin
    /// sign-in, unknown after its one post. Answered server_error, the throttled sign-in is retried by the app's
    /// background syncs, each retry posting the password again.
    func testEachHTTPFailuresCode() async throws {
        let nowhere = try SiteAddresses(
            recorder: URL(string: "http://127.0.0.1:1/recorder/")!, admin: URL(string: "http://127.0.0.1:1/admin")!,
            login: URL(string: "http://localhost:1/admin")!
        )
        let unreachable = await HTTPSiteDriver(
            site: nowhere, bound: 5, unrecognisedAnswerFile: Self.unrecognisedAnswerFile, log: { _, _ in }
        ).answer(.authenticate, with: Self.credentials)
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

    /// A refresh the driver doesn't follow ends the command unknown, and the page that carries it is kept: a second one
    /// in a hop, as refreshes could lead on without end, and one to a host the site was not configured with, as it
    /// would carry the session's address there. The kept page is the only record of where it led.
    func testARefreshNotFollowedEndsTheCommandUnknownWithItsPageKept() async throws {
        for (fault, hop) in [("admin-refresh-again", "GET"), ("admin-refresh-foreign", "POST")] {
            try mockState("fault", fault)
            let (driver, logged) = driver()
            _ = await driver.answer(.authenticate, with: Self.credentials)
            let answer = await driver.answer(.command(.sync), with: Self.credentials)

            XCTAssertEqual(answer, .failed(.unknown, nil), fault)
            XCTAssertEqual(logged.all.filter { $0.hasPrefix("the admin answer not read is kept in ") }.count, 1, fault)
            let kept = try String(contentsOf: Self.unrecognisedAnswerFile, encoding: .utf8)
            XCTAssertTrue(kept.hasPrefix("<!-- \(hop) 127.0.0.1: 200 -->\n"), fault)
            XCTAssertTrue(kept.contains("Frameset//EN"), fault)
        }
        XCTAssertEqual(mockSaid("admin frameset"), 3, "the second refresh not followed: two framesets, then one")
    }

    /// A redirect answering the punch is not followed: a 307 would post the punch again, and a punch is never resent.
    /// It may have landed: punch_unconfirmed.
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
    /// body is held whole in memory, then copied and parsed whole. One line says why and its size, the only record of
    /// it, and nothing is kept: the page last read is not the one that failed.
    func testABodyPastTheCapIsAnUnexpectedAnswer() async throws {
        try mockState("fault", "admin-timecard-oversized", String(SiteConnection.bodyCap + 1))
        let (driver, logged) = driver()
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.sync), with: Self.credentials)

        XCTAssertEqual(answer, .failed(.unknown, nil))
        let pastTheCap = "the answer runs past \(SiteConnection.bodyCap) bytes, so it is not read"
        XCTAssertEqual(logged.all.filter { $0.hasSuffix(pastTheCap) }.count, 1)
        XCTAssertEqual(logged.all.filter { $0.hasPrefix("the admin answer not read is kept in ") }.count, 0)
    }

    /// An admin page of a shape not known is kept for the user to look at, under a comment naming its request: the
    /// page that failed a real sync can't be seen otherwise. The parts known to carry the session or the account are
    /// redacted, as a session id, a pair, a token or the login left in it would sign anyone who sees the file in as the
    /// user, and the rest is kept byte for byte, to make a test page of. They are redacted wherever the page writes
    /// them: a script's escaped address, an absolute or a relative one, a meta refresh's, a query passed as a string of
    /// its own or after an escaped & (&amp;, &#38;, &#038;, &#X26; or \u0026), a value holding = or a nested query,
    /// any input's value in any quotes or none (a page may echo the login), a csrf token's meta. A folder named admin
    /// under another is no session's, and script code is no address, so nothing in either changes. One line in the log
    /// names the file. The page's own refresh waits five minutes, so it is not followed: a page that waits is there to
    /// be read.
    func testAnUnknownAdminPageIsKeptWithItsSessionRedacted() async throws {
        try mockState("fault", "admin-page-unknown")
        let (driver, logged) = driver()
        _ = await driver.answer(.authenticate, with: Self.credentials)
        let answer = await driver.answer(.command(.sync), with: Self.credentials)

        XCTAssertEqual(answer, .failed(.unknown, nil))
        let served = try String(
            contentsOf: Self.repository.appendingPathComponent("remote-emulator/admin/unknown.html"), encoding: .utf8
        )
        let secrets = [
            "0123456789abcdef0123456789abcdef", "/notice/confirm", "/notice/done", "ZZ00YY11XX22WW33", "E-1029",
            "20261126", #"\/notice\/list"#, "T0KEN-5INGLE", "N0NCE-BARE", "L0GIN-ECHO", "C5RF-T0KEN",
            "QzVSRi1UMEtFTg==",
        ]
        let redacted = secrets.reduce(served) { page, secret in
            page.replacingOccurrences(of: secret, with: "redacted")
        }
        let kept = try String(contentsOf: Self.unrecognisedAnswerFile, encoding: .utf8)
        XCTAssertEqual(kept, "<!-- GET 127.0.0.1: 200 -->\n" + redacted)
        XCTAssertEqual(logged.all.filter { $0.hasPrefix("the admin answer not read is kept in ") }.count, 1)
    }

    /// A clock-in past its deadline sends no punch: the queue cancels its Task, and a cancelled one sends nothing more.
    /// The held timecard is served once the deadline has passed, so a command still running would go on to its punch.
    func testAClockInPastItsDeadlineSendsNoPunch() throws {
        try mockState("timecard", "working-not-clocked-in")
        try mockState("fault", "admin-timecard-held")
        let queue = HelperQueue<String>(
            site: site, unrecognisedAnswerFile: Self.unrecognisedAnswerFile,
            timings: HelperTimings(httpRequest: 30, authenticate: 5, sync: 5, clock: 1.5),
            credentials: { .stored(Self.credentials) }, log: { _, _ in }, onEvent: { _ in }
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
