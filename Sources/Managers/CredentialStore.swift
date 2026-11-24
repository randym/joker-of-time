import Foundation
import AppCore

/// The stored credentials and this Mac's browser id, by AppCore's rules: in the keychain in a built app, in UserDefaults
/// (dev keys only) in a local one. Every call runs on the store's own serial queue: a close chooses between an add and
/// an update from its own read, and two first reads of an item 1.1.0 stored would each give it a browser id.
final class CredentialStore: Sendable {
    static let shared = CredentialStore()

    private let queue = DispatchQueue(label: "io.github.randym.JokerOfTime.credentials")
    private let rules: CredentialRules

    private init() {
        let storage: CredentialStorage = AppEnvironment.isLocal ? DevDefaultsStorage() : KeychainStorage()
        rules = CredentialRules(storage: storage)
    }

    /// Reads on the store's queue, waiting for it: call off main.
    func read() -> CredentialsRead {
        queue.sync { rules.read() }
    }

    /// Reads on the store's queue and hands the read to main.
    func read(then completion: @escaping (CredentialsRead) -> Void) {
        queue.async {
            let read = self.rules.read()
            DispatchQueue.main.async { completion(read) }
        }
    }

    /// Saves or clears what Settings holds as it closes, or leaves the store alone, the read and the write in one turn
    /// of the queue, and hands what it did to main.
    func applySettings(
        login: String, typedPassword: String, loginFromRead: Bool, then completion: @escaping (SettingsChange) -> Void
    ) {
        queue.async {
            let change = self.rules.applySettingsClose(
                login: login, typedPassword: typedPassword, loginFromRead: loginFromRead
            )
            DispatchQueue.main.async { completion(change) }
        }
    }
}
