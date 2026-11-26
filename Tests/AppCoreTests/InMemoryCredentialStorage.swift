import Foundation
@testable import AppCore
import HelperClient

/// A storage holding its one item in memory and answering each call as the keychain does: an add over a held item and
/// an update with none held are refused. Its reads, its writes or its removals are refused when told, a removal apart
/// from the writes, so a delete then a refused add leaves nothing, as the keychain's does. Its reads are allowed again
/// when told, as a keychain that refused one read may give the next.
final class InMemoryCredentialStorage: CredentialStorage, @unchecked Sendable {
    static let readRefused = CredentialStorageFailure(message: "the keychain refused the read")
    static let writeRefused = CredentialStorageFailure(message: "the keychain refused the write")
    static let removalRefused = CredentialStorageFailure(message: "the keychain refused the delete")

    private let lock = NSLock()
    private var heldItem: CredentialItem?
    private var refusingReads = false
    private var refusingWrites = false
    private var refusingRemovals = false

    init(item: CredentialItem? = nil) {
        heldItem = item
    }

    /// The item as stored now.
    var item: CredentialItem? {
        lock.lock()
        defer { lock.unlock() }
        return heldItem
    }

    func refuseReads() {
        lock.lock()
        defer { lock.unlock() }
        refusingReads = true
    }

    func allowReads() {
        lock.lock()
        defer { lock.unlock() }
        refusingReads = false
    }

    func refuseWrites() {
        lock.lock()
        defer { lock.unlock() }
        refusingWrites = true
    }

    func refuseRemovals() {
        lock.lock()
        defer { lock.unlock() }
        refusingRemovals = true
    }

    func read() throws(CredentialStorageFailure) -> CredentialItem? {
        lock.lock()
        defer { lock.unlock() }
        if refusingReads { throw Self.readRefused }
        return heldItem
    }

    func add(_ credentials: HelperCredentials) throws(CredentialStorageFailure) {
        lock.lock()
        defer { lock.unlock() }
        guard !refusingWrites, heldItem == nil else { throw Self.writeRefused }
        heldItem = CredentialItem(login: credentials.login, password: credentials.password, browserID: credentials.browserID)
    }

    func update(login: String, password: String) throws(CredentialStorageFailure) {
        lock.lock()
        defer { lock.unlock() }
        guard !refusingWrites, let held = heldItem else { throw Self.writeRefused }
        heldItem = CredentialItem(login: login, password: password, browserID: held.browserID)
    }

    func writeBrowserID(_ browserID: String) throws(CredentialStorageFailure) {
        lock.lock()
        defer { lock.unlock() }
        guard !refusingWrites, let held = heldItem else { throw Self.writeRefused }
        heldItem = CredentialItem(login: held.login, password: held.password, browserID: browserID)
    }

    func remove() throws(CredentialStorageFailure) {
        lock.lock()
        defer { lock.unlock() }
        if refusingRemovals { throw Self.removalRefused }
        heldItem = nil
    }
}
