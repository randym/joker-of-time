import XCTest
@testable import AppCore

/// A failed check is told unless nobody asked (the remit's Rulings, 1.1.0's prompts). Told after a wake or the
/// network's return, it puts up a prompt nobody is waiting for; kept quiet after a command the user gave, the command
/// does nothing and says nothing.
final class CheckNoticeTests: XCTestCase {
    func testAFailedCheckIsQuietOnlyAfterAWakeOrTheNetworksReturn() {
        let told: [(CheckFailure, Notice)] = [
            (.offline, .networkOffline), (.credentialsRequired, .credentialsRequired), (.keychainFailed, .loginFailed),
        ]
        for (failure, notice) in told {
            for command in [AppCommand.sync(.wake), .sync(.network)] {
                XCTAssertNil(command.response(after: failure).notice, "\(command) \(failure)")
            }
            let asked: [AppCommand] = [.sync(.startup), .sync(.settingsClose), .sync(.manual), .sync(.stopWork), .clockIn, .clockOut]
            for command in asked {
                XCTAssertEqual(command.response(after: failure).notice, notice, "\(command) \(failure)")
            }
        }
    }
}
