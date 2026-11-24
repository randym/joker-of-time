import XCTest
@testable import HelperClient

/// Nothing secret is logged (requirement 17): the login, the password and the browser id cross code that logs.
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
