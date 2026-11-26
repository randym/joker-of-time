import XCTest
@testable import AppCore
@testable import HelperClient

/// A read of the store that fails at a turn's start is the keychain's failure, as the checks meet it.
final class CredentialsReadFailureTests: XCTestCase {
    /// The turn sends nothing, its outcome keeps the store's message for the app to record as the checks' read, and
    /// every command answers it as it answers the checks' keychain failure: LoginFailed, or nothing after a wake or the
    /// network's return. Taken for none stored, it put up CredentialsRequired, asking the user for credentials that
    /// are stored while the keychain refused to read them; a provider handing the queue credentials or nothing can't
    /// tell the two apart.
    func testAReadThatFailsAtTheTurnsStartEndsTheCommandAsTheKeychainFailureAndSendsNothing() throws {
        let storage = InMemoryCredentialStorage(
            item: CredentialItem(login: "employee-1", password: "first-password", browserID: "browser-1")
        )
        storage.refuseReads()
        let store = CredentialStore(storage: storage)
        let driver = AcceptingDriver()
        let queue = HelperQueue<String>(
            makeDriver: { driver },
            credentials: { store.read() },
            timings: HelperTimings(httpRequest: 3, authenticate: 3, sync: 3, clock: 3),
            log: { _, _ in },
            onEvent: { _ in }
        )
        var clockInOutcome: HelperOutcome?
        let clockInAnswered = XCTestExpectation(description: "the clock-in answered")
        queue.run(.clockIn, for: "clock-in") { outcome, _ in
            clockInOutcome = outcome
            clockInAnswered.fulfill()
        }
        wait(for: [clockInAnswered], timeout: 5)

        let outcome = try XCTUnwrap(clockInOutcome)
        XCTAssertEqual(outcome.keychainRead, .failed(message: InMemoryCredentialStorage.readRefused.message))
        for command in SyncSource.allCases.map(AppCommand.sync) + [.clockIn, .clockOut] {
            XCTAssertEqual(
                command.response(after: outcome, retriesSoFar: 0, calendar: Timecards.tokyo),
                command.response(after: .keychainFailed),
                "\(command)"
            )
        }
        XCTAssertEqual(driver.namesSent, [])
    }
}
