import XCTest
@testable import HelperClient

/// The pipeline's own rules (requirements 4 and 9): what each failure is answered as, the refusals before a punch,
/// and the confirmation after it.
final class PipelineRulesTests: XCTestCase {
    /// Each failure's code, and after the punch was sent every failure is punch_unconfirmed. A failure after the send
    /// answered as anything else would tell the app nothing was punched, and a punch that landed could be sent again.
    func testEachFailureIsAnsweredAsRequirementNinesTable() {
        let table: [(Error, HelperErrorCode)] = [
            (SiteFailure.unreachable(neverLeft: true), .siteUnreachable), (SiteFailure.unreachable(neverLeft: false), .siteUnreachable),
            (SiteFailure.timedOut, .timeout), (SiteFailure.notFound, .notFound), (SiteFailure.serverError, .serverError),
            (SiteFailure.requestRefused(status: 429), .unknown),
            (SiteFailure.signedOut, .authenticationRequired), (SiteFailure.sessionEndedAfterSignIn, .unknown),
            (SiteFailure.signInRefused, .invalidCredentials),
            (SiteFailure.twoStepAsked, .unknown), (SiteFailure.unsupportedRecorder, .unknown),
            (SiteFailure.noRowForToday, .unreadableTimecard), (SiteFailure.insecureURL, .unknown),
            (SiteFailure.unexpectedAnswer, .unknown), (PipelineEnd.refused(.alreadyClockedIn), .alreadyClockedIn),
            (PipelineEnd.refused(.notClockedIn), .notClockedIn), (PipelineEnd.refused(.alreadyClockedOut), .alreadyClockedOut),
        ]
        for (failure, code) in table {
            XCTAssertEqual(HTTPSiteDriver.code(for: failure, punchSent: false), code, "\(failure)")
            XCTAssertEqual(HTTPSiteDriver.code(for: failure, punchSent: true), .punchUnconfirmed, "\(failure) after the punch")
        }
        XCTAssertEqual(HTTPSiteDriver.code(for: PipelineEnd.punchNotShown, punchSent: true), .punchUnconfirmed)
    }

    /// A punch whose send failed may have landed, punch_unconfirmed, unless its request provably never left,
    /// site_unreachable with nothing punched (requirement 9). Read the one way, a punch that landed is sent again; the
    /// other, one that never left is shown as perhaps landed.
    func testAPunchMayHaveLeftUnlessItsRequestNeverLeft() {
        func code(afterThePunchsSendFailedWith failure: SiteFailure) -> HelperErrorCode {
            HTTPSiteDriver.code(for: failure, punchSent: HTTPSiteDriver.punchMayHaveLeft(after: failure))
        }
        XCTAssertEqual(code(afterThePunchsSendFailedWith: .unreachable(neverLeft: true)), .siteUnreachable)
        for failure in [SiteFailure.unreachable(neverLeft: false), .timedOut, .serverError, .unexpectedAnswer] {
            XCTAssertEqual(code(afterThePunchsSendFailedWith: failure), .punchUnconfirmed, "\(failure)")
        }
    }

    /// A transport error never left only when it proves the request wasn't sent, as requirement 9 names them: no host,
    /// no connection, offline, a TLS failure. One raised after the bytes may have left (a connection lost, a bad answer,
    /// a cancel, a timeout) is not among them: sorted as never left, a punch that landed reads as nothing punched.
    func testATransportErrorNeverLeftOnlyWhenItProvesTheRequestWasNotSent() {
        let neverLeft: [URLError.Code] = [
            .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet, .secureConnectionFailed,
            .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
            .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired,
        ]
        for code in neverLeft {
            XCTAssertEqual(SiteConnection.failure(for: URLError(code)), .unreachable(neverLeft: true), "\(code.rawValue)")
        }
        for code in [URLError.Code.networkConnectionLost, .badServerResponse, .cancelled] {
            XCTAssertEqual(SiteConnection.failure(for: URLError(code)), .unreachable(neverLeft: false), "\(code.rawValue)")
        }
        XCTAssertEqual(SiteConnection.failure(for: URLError(.timedOut)), .timedOut)
    }

    /// A clock-in is refused once today has one; a clock-out once today has one, or when no shift is open, today's or
    /// one since yesterday past midnight. Missed, a punch is sent twice, or a clock-out with nothing to close.
    func testTheRefusals() {
        XCTAssertEqual(HTTPSiteDriver.refusal(of: .clockIn, after: read(today: ("09:00", nil))), .alreadyClockedIn)
        XCTAssertNil(HTTPSiteDriver.refusal(of: .clockIn, after: read(today: (nil, nil))))
        XCTAssertEqual(HTTPSiteDriver.refusal(of: .clockOut, after: read(today: ("09:00", "18:00"))), .alreadyClockedOut)
        XCTAssertEqual(HTTPSiteDriver.refusal(of: .clockOut, after: read(today: (nil, nil), yesterday: ("22:00", "06:00"))), .notClockedIn)
        XCTAssertEqual(HTTPSiteDriver.refusal(of: .clockOut, after: read(today: (nil, nil))), .notClockedIn)
        XCTAssertNil(HTTPSiteDriver.refusal(of: .clockOut, after: read(today: ("09:00", nil))))
        XCTAssertNil(HTTPSiteDriver.refusal(of: .clockOut, after: read(today: (nil, nil), yesterday: ("22:00", nil))), "open since yesterday")
    }

    /// A punch is confirmed only where it wasn't before it was sent: a clock-in on today's row, a clock-out on today's
    /// or yesterday's. Confirmed by a punch already there, a punch that never landed would be told done.
    func testThePunchIsConfirmedOnlyWhereItAppeared() {
        XCTAssertTrue(HTTPSiteDriver.shows(.clockIn, before: read(today: (nil, nil)), after: read(today: ("09:00", nil))))
        XCTAssertFalse(HTTPSiteDriver.shows(.clockIn, before: read(today: ("08:00", nil)), after: read(today: ("08:00", nil))))
        XCTAssertTrue(HTTPSiteDriver.shows(.clockOut, before: read(today: ("09:00", nil)), after: read(today: ("09:00", "18:00"))))
        XCTAssertTrue(HTTPSiteDriver.shows(
            .clockOut, before: read(today: (nil, nil), yesterday: ("22:00", nil)), after: read(today: (nil, nil), yesterday: ("22:00", "06:00"))
        ))
        XCTAssertFalse(HTTPSiteDriver.shows(.clockOut, before: read(today: ("09:00", nil)), after: read(today: ("09:00", nil))))
    }

    private func read(today: (String?, String?), yesterday: (String?, String?)? = nil) -> TimecardRead {
        TimecardRead(
            today: Timecard(date: "2026-11-24", isWorkingDay: true, clockedInAt: today.0, clockedOutAt: today.1, syncedAt: "2026-11-24T09:00:00.000Z"),
            yesterday: yesterday.map { Punches(clockedInAt: $0.0, clockedOutAt: $0.1) }
        )
    }
}
