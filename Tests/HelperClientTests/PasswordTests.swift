import XCTest
@testable import HelperClient

/// The password crosses only in the authenticate request line (requirement 5), and no request line is logged.
final class PasswordTests: FakeHelperTestCase {
    /// Through a sign-in that works and one cut short by a protocol fault, no log line holds the password. The app
    /// writes its log to a plain file in Application Support (Sources/Core/AppLogger.swift).
    func testThePasswordNeverReachesTheLog() throws {
        try startQueue(plan: [
            failed(.authenticationRequired), ok(), ok(),
            failed(.authenticationRequired), "this is not a response",
        ])
        let clockIn = ask(.clockIn)
        let sync = ask(.sync)
        wait(for: [clockIn, sync], timeout: 5)

        XCTAssertEqual(namesRead(), ["clock-in", "authenticate", "clock-in", "sync", "authenticate"])
        XCTAssertEqual(outcome("sync"), .stateUnknown)
        XCTAssertFalse(logs.isEmpty)
        XCTAssertEqual(logs.filter { $0.contains(FakeHelperTestCase.storedCredentials.password) }, [])
    }
}
