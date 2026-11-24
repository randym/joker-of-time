import XCTest
@testable import AppCore

/// What a not-ready state disables (requirement 7). Sync disabled while the site is down, as 1.1.0 had it, leaves the
/// user no way to clear it short of a wake, the network's return or closing Settings.
final class ReadinessTests: XCTestCase {
    func testSyncStaysEnabledWheneverRunningItCouldClearTheState() {
        let siteDown = Readiness(networkConnected: true, credentialsStored: true, keychainFailed: false, siteReachable: false)
        XCTAssertEqual(siteDown.notReadyReason, .siteUnreachable)
        XCTAssertTrue(siteDown.syncEnabled)
        XCTAssertFalse(siteDown.punchesEnabled)

        let keychainFailed = Readiness(
            networkConnected: true, credentialsStored: false, keychainFailed: true, siteReachable: true
        )
        XCTAssertEqual(keychainFailed.notReadyReason, .failedCheck(.keychainFailed))
        XCTAssertTrue(keychainFailed.syncEnabled)

        let offline = Readiness(networkConnected: false, credentialsStored: true, keychainFailed: false, siteReachable: false)
        XCTAssertEqual(offline.notReadyReason, .failedCheck(.offline))
        XCTAssertFalse(offline.syncEnabled)
        XCTAssertFalse(offline.settingsEnabled)

        let noneStored = Readiness(networkConnected: true, credentialsStored: false, keychainFailed: false, siteReachable: true)
        XCTAssertEqual(noneStored.notReadyReason, .failedCheck(.credentialsRequired))
        XCTAssertFalse(noneStored.syncEnabled)
        XCTAssertTrue(noneStored.settingsEnabled)

        let ready = Readiness(networkConnected: true, credentialsStored: true, keychainFailed: false, siteReachable: true)
        XCTAssertNil(ready.notReadyReason)
        XCTAssertTrue(ready.syncEnabled)
        XCTAssertTrue(ready.punchesEnabled)
    }
}
