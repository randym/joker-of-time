import XCTest
@testable import AppCore
import HelperClient

/// Credentials the site refused hold every command back until they are saved again or cleared, and the command that
/// met the refusal told the user. After that, only the user's own Sync, Clock In or Clock Out hears it again, as
/// LoginFailed. Told to every sync the app asks for, it would put up LoginFailed at each wake and timer until fixed;
/// told to nobody, the user's own press would seem to do nothing.
final class CredentialsRefusedTests: XCTestCase {
    func testARefusalHeldFromBeforeIsLoginFailedOnlyForTheUsersOwnAsk() {
        let usersOwn: [AppCommand] = [.sync(.manual), .clockIn, .clockOut]
        let appsOwn: [AppCommand] = [.sync(.startup), .sync(.wake), .sync(.network), .sync(.settingsClose), .sync(.stopWork)]
        for command in usersOwn + appsOwn {
            let response = command.response(after: .credentialsRefused, retriesSoFar: 0, calendar: Timecards.tokyo)
            let expected = CommandResponse(
                siteReachable: nil, retryDelay: nil, notice: usersOwn.contains(command) ? .loginFailed : nil, state: nil,
                considersStartWork: false
            )
            XCTAssertEqual(response, expected, "\(command)")
        }
    }
}
