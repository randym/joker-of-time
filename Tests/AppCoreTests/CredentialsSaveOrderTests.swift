import XCTest
@testable import AppCore
@testable import HelperClient

/// A save reaches the site's queue as a stop before any read of what it saved.
final class CredentialsSaveOrderTests: XCTestCase {
    /// A turn waiting on its read of the store when a save lands is stopped before the read hands it the new
    /// credentials, so nothing goes out on the old account's session. Sent there, a punch would go out in the old
    /// account's session with the new login and browser id, and the stop would drop its outcome: a punch the user never
    /// hears of. The read and the stop reach the queue by different paths, so only the store holding its next call until
    /// main has stopped the queue keeps them in this order.
    func testATurnWaitingOnItsReadWhenASaveLandsSendsNothingOnTheOldSession() {
        let store = CredentialStore(storage: InMemoryCredentialStorage(
            item: CredentialItem(login: "employee-1", password: "first-password", browserID: "browser-1")
        ))
        let driver = AcceptingDriver()
        let queue = HelperQueue<String>(
            makeDriver: { driver },
            credentials: { store.read().credentials },
            timings: HelperTimings(httpRequest: 3, authenticate: 3, sync: 3, clock: 3),
            log: { _, _ in },
            onEvent: { _ in }
        )
        let signedIn = XCTestExpectation(description: "the first account's sync answered")
        queue.run(.sync, for: "sync") { _, _ in signedIn.fulfill() }
        wait(for: [signedIn], timeout: 5)

        let stopped = XCTestExpectation(description: "the save acted on")
        store.applySettings(login: "employee-2", typedPassword: "second-password", loginFromRead: true) { _ in
            // Main slow to take the save: the window a read behind it must not slip through.
            Thread.sleep(forTimeInterval: 0.3)
            queue.stop()
            stopped.fulfill()
        }
        var clockInOutcome: HelperOutcome?
        let clockInAnswered = XCTestExpectation(description: "the clock-in answered")
        queue.run(.clockIn, for: "clock-in") { outcome, _ in
            clockInOutcome = outcome
            clockInAnswered.fulfill()
        }
        wait(for: [stopped, clockInAnswered], timeout: 5)

        XCTAssertEqual(clockInOutcome, .cancelled)
        XCTAssertEqual(driver.namesSent, ["authenticate", "sync"])
    }
}

/// Takes every request, answering ok, and records its name.
private final class AcceptingDriver: SiteDriver {
    private let lock = NSLock()
    private var names: [String] = []

    var namesSent: [String] {
        lock.lock()
        defer { lock.unlock() }
        return names
    }

    func answer(_ request: DriverRequest, with credentials: HelperCredentials) async -> DriverAnswer {
        record(request.name)
        return .ok(nil)
    }

    private func record(_ name: String) {
        lock.lock()
        defer { lock.unlock() }
        names.append(name)
    }
}
