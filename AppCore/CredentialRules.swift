import Foundation
import HelperClient

/// What a read of the stored credentials found.
public enum CredentialsRead {
    case stored(HelperCredentials)
    case noneStored
    /// The message is the one Settings shows.
    case failed(message: String)

    public var keychainRead: KeychainRead {
        switch self {
        case .stored(let credentials): return .stored(login: credentials.login)
        case .noneStored: return .noneStored
        case .failed(let message): return .failed(message: message)
        }
    }

    public var credentials: HelperCredentials? {
        guard case .stored(let credentials) = self else { return nil }
        return credentials
    }
}

/// What closing Settings did to the stored credentials.
public struct SettingsChange: Equatable {
    /// What is stored after it, as read, saved or cleared.
    public let read: KeychainRead
    /// Saved or cleared: whatever the queue signed in with is replaced.
    public let changed: Bool
    /// A login and a password are stored: 1.1.0 asked the settings-close sync only then, as one without them can only
    /// fail.
    public let canSync: Bool
}

/// The decisions over the stored credentials: the browser id each read gives, and what closing Settings saves, clears
/// or leaves alone. The storage does what they say; the caller keeps its calls one at a time.
public struct CredentialRules: Sendable {
    private enum Change {
        /// Nothing is stored: a new item, with a new browser id.
        case add(login: String, password: String)
        /// An item is stored, read or not: changed in place, keeping its browser id. A delete then an add would lose
        /// the item, its browser id with it, to a refused add.
        case update(login: String, password: String)
        case clear
    }

    private let storage: CredentialStorage

    public init(storage: CredentialStorage) {
        self.storage = storage
    }

    /// The stored credentials, with this Mac's browser id.
    public func read() -> CredentialsRead {
        do throws(CredentialStorageFailure) {
            guard let item = try storage.read() else { return .noneStored }
            let browserID = try self.browserID(of: item)
            return .stored(HelperCredentials(login: item.login, password: item.password, browserID: browserID))
        } catch {
            return .failed(message: error.message)
        }
    }

    /// Saves or clears what Settings holds as it closes, or leaves the store alone. `loginFromRead` says a read that
    /// succeeded filled the login field. The browser id is this Mac's, kept across saves: the recorder knows the Mac by
    /// it. A save or a clear the storage refuses is its failure, the item as it was: nothing the queue signed in with
    /// changed, so it keeps its session, as a reset would let it sign in again with a password the site refused.
    public func applySettingsClose(login: String, typedPassword: String, loginFromRead: Bool) -> SettingsChange {
        let login = login.trimmingCharacters(in: .whitespaces)
        let before = read()
        guard let change = Self.change(
            from: before, login: login, typedPassword: typedPassword, loginFromRead: loginFromRead
        ) else {
            let canSync = before.credentials.map { Self.canSignIn(login: $0.login, password: $0.password) } ?? false
            return SettingsChange(read: before.keychainRead, changed: false, canSync: canSync)
        }
        do throws(CredentialStorageFailure) {
            return try apply(change)
        } catch {
            return SettingsChange(read: .failed(message: error.message), changed: false, canSync: false)
        }
    }

    private func apply(_ change: Change) throws(CredentialStorageFailure) -> SettingsChange {
        switch change {
        case .add(let login, let password):
            try storage.add(HelperCredentials(login: login, password: password, browserID: UUID().uuidString))
            return Self.saved(login: login, password: password)
        case .update(let login, let password):
            try storage.update(login: login, password: password)
            return Self.saved(login: login, password: password)
        case .clear:
            try storage.remove()
            return SettingsChange(read: .noneStored, changed: true, canSync: false)
        }
    }

    /// The item's browser id. An item 1.1.0 stored has none: it gets one now, kept from then on. An id made and not kept
    /// would change at every turn, so a refused write fails the read.
    private func browserID(of item: CredentialItem) throws(CredentialStorageFailure) -> String {
        if let browserID = item.browserID { return browserID }
        let made = UUID().uuidString
        try storage.writeBrowserID(made)
        return made
    }

    /// A login no read filled is not one the user was shown: the field is as Settings opened it before a read
    /// succeeded, or as typed, and taken as an edit an empty one would save an empty login over the stored one. So
    /// without a login from a read, only a login and a password both typed save. With nothing stored, empty fields change
    /// nothing: 1.1.0 cleared, stopping the queue and resetting the session at every such close. Over an item that
    /// couldn't be read, only a typed password saves: a clear would delete an item that only failed to read, and a login
    /// saved alone would replace its password with an empty one.
    private static func change(
        from before: CredentialsRead, login: String, typedPassword: String, loginFromRead: Bool
    ) -> Change? {
        guard loginFromRead || (!login.isEmpty && !typedPassword.isEmpty) else { return nil }
        switch before {
        case .stored(let stored):
            return change(from: stored, login: login, typedPassword: typedPassword)
        case .noneStored:
            guard !login.isEmpty || !typedPassword.isEmpty else { return nil }
            return .add(login: login, password: typedPassword)
        case .failed:
            guard !typedPassword.isEmpty else { return nil }
            return .update(login: login, password: typedPassword)
        }
    }

    /// 1.1.0's rule for closing Settings: a changed login or a typed password saves, keeping the stored password when
    /// none is typed; an empty login with no password to keep clears; anything else changes nothing.
    private static func change(from stored: HelperCredentials, login: String, typedPassword: String) -> Change? {
        guard stored.login != login || !typedPassword.isEmpty else { return nil }
        let password = typedPassword.isEmpty ? stored.password : typedPassword
        if login.isEmpty && password.isEmpty { return .clear }
        return .update(login: login, password: password)
    }

    private static func saved(login: String, password: String) -> SettingsChange {
        SettingsChange(read: .stored(login: login), changed: true, canSync: canSignIn(login: login, password: password))
    }

    private static func canSignIn(login: String, password: String) -> Bool {
        !login.isEmpty && !password.isEmpty
    }
}
