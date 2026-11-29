import Foundation
import HelperClient

/// Where the credentials are kept, as one item: the keychain in a built app, UserDefaults in a local one. Its calls are
/// the keychain's own, made one at a time on CredentialStore's queue.
public protocol CredentialStorage: Sendable {
    /// The item, or nil when none is stored.
    func read() throws(CredentialStorageFailure) -> CredentialItem?
    /// Stores these credentials as the item, the browser id with them, when none is stored.
    func add(_ credentials: HelperCredentials) throws(CredentialStorageFailure)
    /// Gives the stored item this login and password in place, its browser id as it is. Refused, the item stays as it
    /// was.
    func update(login: String, password: String) throws(CredentialStorageFailure)
    /// Gives the stored item this browser id.
    func writeBrowserID(_ browserID: String) throws(CredentialStorageFailure)
    /// Removes the item, its browser id with it, and throws unless it is gone.
    func remove() throws(CredentialStorageFailure)
}

/// The stored item as read.
public struct CredentialItem: Equatable, Sendable {
    public let login: String
    public let password: String
    /// Nil for an item 1.1.0 stored, which had none.
    public let browserID: String?

    public init(login: String, password: String, browserID: String?) {
        self.login = login
        self.password = password
        self.browserID = browserID
    }
}

/// A read or a write the storage couldn't make, with the message Settings shows.
public struct CredentialStorageFailure: Error, Equatable {
    public let message: String

    public init(message: String) {
        self.message = message
    }
}
