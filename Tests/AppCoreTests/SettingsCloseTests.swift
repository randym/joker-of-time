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
        let change = CredentialRules(storage: storage).applySettingsClose(
            login: "employee-1", typedPassword: "", loginFromRead: true
        )

        XCTAssertEqual(change, SettingsChange(read: .stored(login: "employee-1"), changed: false, canSync: true))
        XCTAssertEqual(storage.item, stored)
    }

    /// A changed login saves with the stored password, as none was typed: 1.1.0's rule.
    func testAChangedLoginSavesKeepingTheStoredPassword() {
        let storage = InMemoryCredentialStorage(item: stored)
        let change = CredentialRules(storage: storage).applySettingsClose(
            login: " employee-2 ", typedPassword: "", loginFromRead: true
        )

        XCTAssertEqual(change, SettingsChange(read: .stored(login: "employee-2"), changed: true, canSync: true))
        XCTAssertEqual(storage.item, CredentialItem(login: "employee-2", password: "correct-horse", browserID: "browser-1"))
    }

    /// A typed password saves, the login unchanged: the change that lifts a refusal of the old password.
    func testATypedPasswordSaves() {
        let storage = InMemoryCredentialStorage(item: stored)
        let change = CredentialRules(storage: storage).applySettingsClose(
            login: "employee-1", typedPassword: "battery", loginFromRead: true
        )

        XCTAssertEqual(change, SettingsChange(read: .stored(login: "employee-1"), changed: true, canSync: true))
        XCTAssertEqual(storage.item, CredentialItem(login: "employee-1", password: "battery", browserID: "browser-1"))
    }

    /// An emptied login with no password to keep clears the store: 1.1.0's rule.
    func testAnEmptiedLoginWithNoPasswordToKeepClears() {
        let storage = InMemoryCredentialStorage(item: CredentialItem(login: "employee-1", password: "", browserID: "browser-1"))
        let change = CredentialRules(storage: storage).applySettingsClose(login: "", typedPassword: "", loginFromRead: true)

        XCTAssertEqual(change, SettingsChange(read: .noneStored, changed: true, canSync: false))
        XCTAssertNil(storage.item)
    }

    /// A clear the storage refuses is its failure, and the item stays. Reported cleared, the app would say nothing is
    /// stored and stop the queue, and the next launch would sign in with what still is.
    func testARefusedClearIsAFailureAndKeepsTheItem() {
        let clearable = CredentialItem(login: "employee-1", password: "", browserID: "browser-1")
        let storage = InMemoryCredentialStorage(item: clearable)
        storage.refuseRemovals()
        let change = CredentialRules(storage: storage).applySettingsClose(login: "", typedPassword: "", loginFromRead: true)

        XCTAssertEqual(
            change,
            SettingsChange(read: .failed(message: InMemoryCredentialStorage.removalRefused.message), changed: false, canSync: false)
        )
        XCTAssertEqual(storage.item, clearable)
    }

    /// Over an item that couldn't be read, only a typed password saves. A close with the fields empty, or with the login
    /// an earlier read showed, changes nothing and the read stays the failure: 1.1.0 deleted the item, or saved the
    /// login with an empty password over it.
    func testOverAnUnreadableItemOnlyATypedPasswordSaves() {
        let storage = InMemoryCredentialStorage(item: stored)
        storage.refuseReads()
        let rules = CredentialRules(storage: storage)
        let unreadable = SettingsChange(
            read: .failed(message: InMemoryCredentialStorage.readRefused.message), changed: false, canSync: false
        )

        for login in ["", "employee-1"] {
            XCTAssertEqual(rules.applySettingsClose(login: login, typedPassword: "", loginFromRead: true), unreadable, login)
            XCTAssertEqual(storage.item, stored, login)
        }
        let change = rules.applySettingsClose(login: "employee-1", typedPassword: "battery", loginFromRead: true)
        XCTAssertEqual(change, SettingsChange(read: .stored(login: "employee-1"), changed: true, canSync: true))
        XCTAssertEqual(storage.item?.password, "battery")
    }

    /// A login no read filled is not taken as the user's edit: only a login and a password both typed save. Taken as
    /// one, the field as Settings opened before a read succeeded would save its empty login over the stored one, and
    /// every command after would sign in with it.
    func testALoginNoReadFilledSavesOnlyWithBothFieldsTyped() {
        let storage = InMemoryCredentialStorage(item: stored)
        let rules = CredentialRules(storage: storage)
        let unchanged = SettingsChange(read: .stored(login: "employee-1"), changed: false, canSync: true)

        for (login, password) in [("", ""), ("employee-2", ""), ("", "battery")] {
            let change = rules.applySettingsClose(login: login, typedPassword: password, loginFromRead: false)
            XCTAssertEqual(change, unchanged, "\(login), \(password)")
            XCTAssertEqual(storage.item, stored, "\(login), \(password)")
        }
        XCTAssertEqual(
            rules.applySettingsClose(login: "employee-2", typedPassword: "battery", loginFromRead: false),
            SettingsChange(read: .stored(login: "employee-2"), changed: true, canSync: true)
        )
        XCTAssertEqual(storage.item, CredentialItem(login: "employee-2", password: "battery", browserID: "browser-1"))
    }

    /// With nothing stored, a close with the fields empty changes nothing: 1.1.0 cleared, stopping the queue and
    /// resetting the session at every such close. Filled, they save.
    func testWithNothingStoredOnlyFilledFieldsSave() {
        let storage = InMemoryCredentialStorage()
        let rules = CredentialRules(storage: storage)

        XCTAssertEqual(
            rules.applySettingsClose(login: "", typedPassword: "", loginFromRead: true),
            SettingsChange(read: .noneStored, changed: false, canSync: false)
        )
        XCTAssertEqual(
            rules.applySettingsClose(login: "employee-1", typedPassword: "correct-horse", loginFromRead: true),
            SettingsChange(read: .stored(login: "employee-1"), changed: true, canSync: true)
        )
    }

    /// A save the storage refuses is its failure, and the item stored before it stays, its password and browser id with
    /// it: the save changes the item in place, where a delete then a refused add would leave nothing. What the queue
    /// signed in with is still stored, so it keeps its session; Settings shows the storage's message, and no sync is
    /// asked.
    func testARefusedSaveIsAFailureAndKeepsTheOldItem() {
        let storage = InMemoryCredentialStorage(item: stored)
        storage.refuseWrites()
        let change = CredentialRules(storage: storage).applySettingsClose(
            login: "employee-1", typedPassword: "battery", loginFromRead: true
        )

        XCTAssertEqual(
            change,
            SettingsChange(read: .failed(message: InMemoryCredentialStorage.writeRefused.message), changed: false, canSync: false)
        )
        XCTAssertEqual(storage.item, stored)
    }
}
