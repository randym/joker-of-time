import XCTest
@testable import HelperClient

/// Nothing secret is logged: the login, the password and the browser id cross code that logs.
final class SecretsTests: XCTestCase {
    /// Every printed form of the credentials, alone or inside a turn's step, holds none of the three: one interpolated
    /// into a log line would put the password in the log.
    func testTheCredentialsPrintNoneOfTheirValues() {
        let credentials = HelperCredentials(
            login: "employee-7731", password: "correct-horse-battery-staple", browserID: "browser-5c1d"
        )
        let step = HelperTurn<String>.Next.sendAuthenticate(credentials)
        var dumped = ""
        dump(credentials, to: &dumped)
        var dumpedStep = ""
        dump(step, to: &dumpedStep)
        let printed = [
            "\(credentials)", String(reflecting: credentials), dumped, "\(step)", String(reflecting: step), dumpedStep,
        ]

        for form in printed {
            for secret in [credentials.login, credentials.password, credentials.browserID] {
                XCTAssertFalse(form.contains(secret), "printed as: \(form)")
            }
        }
    }

}

/// Nothing secret reaches the log of a queue the app makes, against the mock, where secrets cross.
final class SecretsInTheLogTests: RemoteEmulatorTestCase {
    /// A sign-in and a punch through the queue the app makes leave no line in its log holding the login, the password,
    /// the browser id, a gateway token, an admin address with its session (a page's line shows it as <id>), or a pair's
    /// value.
    func testASignInAndAPunchLogNothingSecret() throws {
        try mockState("timecard", "working-not-clocked-in")
        let logged = Lines()
        let queue = HelperQueue<String>(
            site: site, unrecognisedAnswerFile: Self.unrecognisedAnswerFile, credentials: { .stored(Self.credentials) },
            log: { _, line in logged.append(line) }, onEvent: { _ in }
        )
        let answered = expectation(description: "clock-in answered")
        var heard: HelperOutcome?
        queue.run(.clockIn, for: "clock-in") { outcome, _ in
            heard = outcome
            answered.fulfill()
        }
        wait(for: [answered], timeout: 30)
        queue.stop()

        guard case .success(_?) = heard else { return XCTFail(String(describing: heard)) }
        XCTAssertFalse(logged.all.isEmpty)
        for line in logged.all {
            for secret in [Self.credentials.login, Self.credentials.password, Self.credentials.browserID] {
                XCTAssertFalse(line.contains(secret), line)
            }
            XCTAssertNil(line.range(of: "/admin/[^<]", options: .regularExpression), "an admin address: \(line)")
            XCTAssertNil(line.range(of: "[0-9a-f]{24}", options: .regularExpression), "a token: \(line)")
            XCTAssertNil(line.range(of: "[A-Z0-9]{16}", options: .regularExpression), "a pair's value: \(line)")
        }
    }
}
