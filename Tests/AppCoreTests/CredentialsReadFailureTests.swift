import XCTest
@testable import AppCore
@testable import HelperClient

/// A read of the store that fails at a turn's start is the keychain's failure, as the checks meet it.
final class CredentialsReadFailureTests: XCTestCase {
    private let item = CredentialItem(login: "employee-1", password: "first-password", browserID: "browser-1")

    /// The turn sends nothing, its outcome keeps the store's message for the app to record as the checks' read, and
    /// every command answers it as it answers the checks' keychain failure: LoginFailed, or nothing after a wake or the
    /// network's return. Taken for none stored, it put up CredentialsRequired, asking the user for credentials that
    /// are stored while the keychain refused to read them; a provider handing the queue credentials or nothing can't
    /// tell the two apart. A punch's follow-up sync whose read fails has that read recorded the same way, and still
    /// owes its sync, as a cancelled one does: ended owing none, the next command went out with no sync before it while
    /// nobody knew whether the punch had landed.
    func testAReadThatFailsAtTheTurnsStartEndsTheCommandAsTheKeychainFailureAndSendsNothing() throws {
        let storage = InMemoryCredentialStorage(item: item)
        storage.refuseReads()
        let driver = AcceptingDriver()
        let queue = makeQueue(over: storage, driver: driver)

        let clockIn = try outcome(of: .clockIn, on: queue)
        XCTAssertEqual(clockIn.keychainRead, .failed(message: InMemoryCredentialStorage.readRefused.message))
        for command in SyncSource.allCases.map(AppCommand.sync) + [.clockIn, .clockOut] {
            XCTAssertEqual(
                command.response(after: clockIn, retriesSoFar: 0, calendar: Timecards.tokyo),
                command.response(after: .keychainFailed),
                "\(command)"
            )
        }
        XCTAssertEqual(driver.namesSent, [])

        let followUpStorage = InMemoryCredentialStorage(item: item)
        let unconfirmingDriver = UnconfirmedClockInDriver(beforeAnsweringClockIn: followUpStorage.refuseReads)
        let followUpQueue = makeQueue(over: followUpStorage, driver: unconfirmingDriver)

        let unconfirmedClockIn = try outcome(of: .clockIn, on: followUpQueue)
        XCTAssertEqual(unconfirmedClockIn.keychainRead, .failed(message: InMemoryCredentialStorage.readRefused.message))
        XCTAssertEqual(unconfirmingDriver.namesSent, ["authenticate", "clock-in"])

        followUpStorage.allowReads()
        _ = try outcome(of: .clockOut, on: followUpQueue)
        XCTAssertEqual(unconfirmingDriver.namesSent, ["authenticate", "clock-in", "sync", "clock-out"])
    }

    private func makeQueue(over storage: InMemoryCredentialStorage, driver: SiteDriver) -> HelperQueue<String> {
        let store = CredentialStore(storage: storage)
        return HelperQueue<String>(
            makeDriver: { driver },
            credentials: { store.read() },
            timings: HelperTimings(httpRequest: 3, authenticate: 3, sync: 3, clock: 3),
            log: { _, _ in },
            onEvent: { _ in }
        )
    }

    private func outcome(of command: HelperCommand, on queue: HelperQueue<String>) throws -> HelperOutcome {
        var heard: HelperOutcome?
        let answered = XCTestExpectation(description: "the \(command.rawValue) answered")
        queue.run(command, for: command.rawValue) { outcome, _ in
            heard = outcome
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
        return try XCTUnwrap(heard)
    }
}

/// Answers the clock-in punch_unconfirmed once `beforeAnsweringClockIn` has run, and every other request ok, recording
/// each request's name through an AcceptingDriver.
private final class UnconfirmedClockInDriver: SiteDriver {
    private let accepting = AcceptingDriver()
    private let beforeAnsweringClockIn: () -> Void

    init(beforeAnsweringClockIn: @escaping () -> Void) {
        self.beforeAnsweringClockIn = beforeAnsweringClockIn
    }

    var namesSent: [String] {
        accepting.namesSent
    }

    func answer(_ request: DriverRequest, with credentials: HelperCredentials) async -> DriverAnswer {
        let answer = await accepting.answer(request, with: credentials)
        guard request == .command(.clockIn) else { return answer }
        beforeAnsweringClockIn()
        return .failed(.punchUnconfirmed, nil)
    }
}
