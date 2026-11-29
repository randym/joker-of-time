import XCTest
@testable import AppCore

/// Nothing asked before a stop is carried out. The stop comes with a change of credentials, and a turn asked before it
/// may still answer: carried out, it applies the replaced account's day, or puts up a prompt about credentials the user
/// has already replaced.
final class CredentialsChangeTests: XCTestCase {
    func testAnAskMadeBeforeTheLatestStopIsNotCurrent() {
        var numbering = AskNumbering()
        let before = numbering.ask(.sync(.startup), retriesSoFar: 0)
        numbering.markStop()
        let after = numbering.ask(.sync(.settingsClose), retriesSoFar: 0)
        XCTAssertFalse(numbering.isCurrent(before))
        XCTAssertTrue(numbering.isCurrent(after))
    }
}
