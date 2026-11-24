import Foundation
@testable import AppCore
import HelperClient

/// A storage holding its one item in memory, as the keychain holds it, which refuses its reads, its writes or its
/// removals when told.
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

    func write(_ credentials: HelperCredentials) throws(CredentialStorageFailure) {
        lock.lock()
        defer { lock.unlock() }
        if refusingWrites { throw Self.writeRefused }
        heldItem = CredentialItem(login: credentials.login, password: credentials.password, browserID: credentials.browserID)
    }

    func writeBrowserID(_ browserID: String) throws(CredentialStorageFailure) {
        lock.lock()
        defer { lock.unlock() }
        if refusingWrites { throw Self.writeRefused }
        heldItem = heldItem.map { CredentialItem(login: $0.login, password: $0.password, browserID: browserID) }
    }

    func remove() throws(CredentialStorageFailure) {
        lock.lock()
        defer { lock.unlock() }
        if refusingRemovals { throw Self.removalRefused }
        heldItem = nil
    }
}
