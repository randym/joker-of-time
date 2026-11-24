import XCTest
@testable import AppCore

/// The checks stop at the first failure (requirement 4). Run on, as 1.1.0's did, a later check's failure decides the
/// prompt, and the keychain is read, perhaps behind a keychain prompt, for a command that can't run.
final class ChecksTests: XCTestCase {
    func testTheChecksStopAtTheFirstFailure() {
        var reads = 0
        let offline = CommandChecks.run(networkConnected: false, readKeychain: {
            reads += 1
            return .failed(message: "locked")
        })
        XCTAssertEqual(offline, CommandChecks(failure: .offline, keychainRead: nil))
        XCTAssertEqual(reads, 0, "offline: the keychain is not read")

        XCTAssertEqual(
            CommandChecks.run(networkConnected: true, readKeychain: { .noneStored }),
            CommandChecks(failure: .credentialsRequired, keychainRead: .noneStored)
        )
        XCTAssertEqual(
            CommandChecks.run(networkConnected: true, readKeychain: { .failed(message: "locked") }),
            CommandChecks(failure: .keychainFailed, keychainRead: .failed(message: "locked"))
        )
        XCTAssertEqual(
            CommandChecks.run(networkConnected: true, readKeychain: { .stored(login: "someone") }),
            CommandChecks(failure: nil, keychainRead: .stored(login: "someone"))
        )
    }
}
