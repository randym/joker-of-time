import XCTest
@testable import AppCore

/// What closing Settings does to the stored credentials, one test per branch of its rule. A close wrongly read as a
/// change stops the queue and resets the session, dropping what was asked, or deletes credentials the user never
/// touched; one wrongly read as no change keeps a refused session after the user fixed the password, and nothing signs
/// in until a restart. The user pays, and nothing shows it.
final class SettingsCloseTests: XCTestCase {
    private let stored = CredentialItem(login: "employee-1", password: "correct-horse", browserID: "browser-1")

    /// A close with the login as stored and no password typed changes nothing, and syncs: 1.1.0's rule.
    func testACloseChangingNothingLeavesTheStoreAndSyncs() {
        let storage = InMemoryCredentialStorage(item: stored)
        let change = CredentialRules(storage: storage).applySettingsClose(login: "employee-1", typedPassword: "")

        XCTAssertEqual(change, SettingsChange(read: .stored(login: "employee-1"), changed: false, canSync: true))
        XCTAssertEqual(storage.item, stored)
    }

    /// A changed login saves with the stored password, as none was typed: 1.1.0's rule.
    func testAChangedLoginSavesKeepingTheStoredPassword() {
        let storage = InMemoryCredentialStorage(item: stored)
        let change = CredentialRules(storage: storage).applySettingsClose(login: " employee-2 ", typedPassword: "")

        XCTAssertEqual(change, SettingsChange(read: .stored(login: "employee-2"), changed: true, canSync: true))
        XCTAssertEqual(storage.item, CredentialItem(login: "employee-2", password: "correct-horse", browserID: "browser-1"))
    }

    /// A typed password saves, the login unchanged: the change that lifts a refusal of the old password.
    func testATypedPasswordSaves() {
        let storage = InMemoryCredentialStorage(item: stored)
        let change = CredentialRules(storage: storage).applySettingsClose(login: "employee-1", typedPassword: "battery")

        XCTAssertEqual(change, SettingsChange(read: .stored(login: "employee-1"), changed: true, canSync: true))
        XCTAssertEqual(storage.item, CredentialItem(login: "employee-1", password: "battery", browserID: "browser-1"))
    }

    /// An emptied login with no password to keep clears the store: 1.1.0's rule.
    func testAnEmptiedLoginWithNoPasswordToKeepClears() {
        let storage = InMemoryCredentialStorage(item: CredentialItem(login: "employee-1", password: "", browserID: "browser-1"))
        let change = CredentialRules(storage: storage).applySettingsClose(login: "", typedPassword: "")

        XCTAssertEqual(change, SettingsChange(read: .noneStored, changed: true, canSync: false))
        XCTAssertNil(storage.item)
    }

    /// Over an item that couldn't be read, only a typed password saves. A close with the fields empty, or with the login
    /// an earlier read showed, changes nothing and the read stays the failure: 1.1.0 deleted the item, or saved the
    /// login with an empty password over it.
    func testOverAnUnreadableItemOnlyATypedPasswordSaves() {
        let storage = InMemoryCredentialStorage(item: stored)
        storage.refuseReads()
        let unreadable = SettingsChange(
            read: .failed(message: InMemoryCredentialStorage.readRefused.message), changed: false, canSync: false
        )

        for login in ["", "employee-1"] {
            XCTAssertEqual(CredentialRules(storage: storage).applySettingsClose(login: login, typedPassword: ""), unreadable, login)
            XCTAssertEqual(storage.item, stored, login)
        }
        let change = CredentialRules(storage: storage).applySettingsClose(login: "employee-1", typedPassword: "battery")
        XCTAssertEqual(change, SettingsChange(read: .stored(login: "employee-1"), changed: true, canSync: true))
        XCTAssertEqual(storage.item?.password, "battery")
    }

    /// With nothing stored, a close with the fields empty changes nothing: 1.1.0 cleared, stopping the queue and
    /// resetting the session at every such close. Filled, they save.
    func testWithNothingStoredOnlyFilledFieldsSave() {
        let storage = InMemoryCredentialStorage()
        let rules = CredentialRules(storage: storage)

        XCTAssertEqual(
            rules.applySettingsClose(login: "", typedPassword: ""),
            SettingsChange(read: .noneStored, changed: false, canSync: false)
        )
        XCTAssertEqual(
            rules.applySettingsClose(login: "employee-1", typedPassword: "correct-horse"),
            SettingsChange(read: .stored(login: "employee-1"), changed: true, canSync: true)
        )
    }

    /// A save the storage refuses is no change: the queue keeps its session, Settings shows the storage's message, and
    /// no sync is asked.
    func testARefusedSaveIsNoChange() {
        let storage = InMemoryCredentialStorage(item: stored)
        storage.refuseWrites()
        let change = CredentialRules(storage: storage).applySettingsClose(login: "employee-1", typedPassword: "battery")

        XCTAssertEqual(
            change,
            SettingsChange(read: .failed(message: InMemoryCredentialStorage.writeRefused.message), changed: false, canSync: false)
        )
    }
}
