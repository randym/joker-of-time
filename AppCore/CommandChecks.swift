import Foundation

/// A check that stops a command before it reaches the queue.
public enum CheckFailure: Equatable {
    case offline
    case credentialsRequired
    case keychainFailed
}

/// What reading the stored credentials found.
public enum KeychainRead: Equatable {
    /// Credentials are stored for this login.
    case stored(login: String)
    case noneStored
    /// The read failed; the message is the one Settings shows.
    case failed(message: String)

    /// The login Settings shows from this read: the stored one, empty when none is stored, none when the read failed.
    public var loginToShow: String? {
        switch self {
        case .stored(let login): return login
        case .noneStored: return ""
        case .failed: return nil
        }
    }
}

/// The checks a command runs first, and the keychain read they made, for the app to record.
public struct CommandChecks: Equatable {
    /// The first check that failed, or nil when all passed.
    public let failure: CheckFailure?
    /// Nil when the checks stopped before the keychain.
    public let keychainRead: KeychainRead?

    /// The network, then the keychain; the first that fails stops the rest. The keychain comes last: a read can wait on
    /// the user's answer to a keychain prompt, which a command that can't run anyway shouldn't ask for.
    public static func run(networkConnected: Bool, readKeychain: () -> KeychainRead) -> CommandChecks {
        guard networkConnected else { return CommandChecks(failure: .offline, keychainRead: nil) }
        let read = readKeychain()
        switch read {
        case .stored: return CommandChecks(failure: nil, keychainRead: read)
        case .noneStored: return CommandChecks(failure: .credentialsRequired, keychainRead: read)
        case .failed: return CommandChecks(failure: .keychainFailed, keychainRead: read)
        }
    }
}
