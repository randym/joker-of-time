import XCTest
@testable import AppCore

/// The browser id is one per Mac: made once, kept across saves, given to an item 1.1.0 stored, gone with the
/// credentials. One made again at a save or a read presents the Mac to the recorder as a new browser at the next punch;
/// one kept after a clear gives the next account the last one's. The user pays at the first punch after, quietly.
final class BrowserIDTests: XCTestCase {
    /// The first save makes it, and every read after gives that one.
    func testTheFirstSaveMakesItAndReadsGiveIt() throws {
        let storage = InMemoryCredentialStorage()
        let rules = CredentialRules(storage: storage)
        _ = rules.applySettingsClose(login: "employee-1", typedPassword: "correct-horse", loginFromRead: true)

        let made = try XCTUnwrap(storage.item?.browserID)
        XCTAssertEqual(rules.read().credentials?.browserID, made)
        XCTAssertEqual(rules.read().credentials?.browserID, made)
    }

    /// A changed login and a new password keep it.
    func testSavesKeepIt() {
        let storage = InMemoryCredentialStorage(
            item: CredentialItem(login: "employee-1", password: "correct-horse", browserID: "browser-1")
        )
        let rules = CredentialRules(storage: storage)

        _ = rules.applySettingsClose(login: "employee-2", typedPassword: "", loginFromRead: true)
        XCTAssertEqual(storage.item?.browserID, "browser-1")
        _ = rules.applySettingsClose(login: "employee-2", typedPassword: "battery", loginFromRead: true)
        XCTAssertEqual(storage.item?.browserID, "browser-1")
    }

    /// A save over an item that couldn't be read keeps the id the item has: the save changes the login and the password
    /// in place and makes none. An item without one gets one only from a read that succeeds, below.
    func testASaveOverAnUnreadableItemKeepsTheIDItHasAndMakesNone() {
        let withID = InMemoryCredentialStorage(
            item: CredentialItem(login: "employee-1", password: "correct-horse", browserID: "browser-1")
        )
        let withoutID = InMemoryCredentialStorage(
            item: CredentialItem(login: "employee-1", password: "correct-horse", browserID: nil)
        )
        for storage in [withID, withoutID] {
            storage.refuseReads()
            _ = CredentialRules(storage: storage).applySettingsClose(
                login: "employee-1", typedPassword: "battery", loginFromRead: true
            )
        }

        XCTAssertEqual(withID.item, CredentialItem(login: "employee-1", password: "battery", browserID: "browser-1"))
        XCTAssertEqual(withoutID.item, CredentialItem(login: "employee-1", password: "battery", browserID: nil))
    }

    /// An item 1.1.0 stored, which has none, gets one at its first read, written back and given from then on. When the
    /// write is refused the read fails: an id given and not kept would change at every turn.
    func testAnItemWithoutOneGetsOneAtItsFirstReadAndKeepsIt() throws {
        let storage = InMemoryCredentialStorage(item: CredentialItem(login: "employee-1", password: "correct-horse", browserID: nil))
        let rules = CredentialRules(storage: storage)

        let given = try XCTUnwrap(rules.read().credentials?.browserID)
        XCTAssertEqual(storage.item?.browserID, given)
        XCTAssertEqual(rules.read().credentials?.browserID, given)

        let refusing = InMemoryCredentialStorage(item: CredentialItem(login: "employee-1", password: "correct-horse", browserID: nil))
        refusing.refuseWrites()
        XCTAssertEqual(
            CredentialRules(storage: refusing).read().keychainRead,
            .failed(message: InMemoryCredentialStorage.writeRefused.message)
        )
    }

    /// A clear removes it with the credentials: the next save makes a new one.
    func testAClearRemovesIt() throws {
        let storage = InMemoryCredentialStorage(item: CredentialItem(login: "employee-1", password: "", browserID: "browser-1"))
        let rules = CredentialRules(storage: storage)

        _ = rules.applySettingsClose(login: "", typedPassword: "", loginFromRead: true)
        XCTAssertNil(storage.item)
        _ = rules.applySettingsClose(login: "employee-2", typedPassword: "battery", loginFromRead: true)
        let made = try XCTUnwrap(storage.item?.browserID)
        XCTAssertNotEqual(made, "browser-1")
    }
}
