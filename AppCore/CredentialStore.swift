import Foundation
import HelperClient

/// The stored credentials and this Mac's browser id, by CredentialRules over the storage given. Every call runs on the
/// store's own serial queue: a close chooses between an add and an update from its own read, and two first reads of an
/// item 1.1.0 stored would each give it a browser id.
public final class CredentialStore: Sendable {
    private let queue = DispatchQueue(label: "io.github.randym.JokerOfTime.credentials")
    private let rules: CredentialRules

    public init(storage: CredentialStorage) {
        rules = CredentialRules(storage: storage)
    }

    /// Reads on the store's queue, waiting for it: never from main, which a close's turn waits on.
    public func read() -> CredentialsRead {
        queue.sync { rules.read() }
    }

    /// Reads on the store's queue and hands the read to main.
    public func read(then completion: @escaping (CredentialsRead) -> Void) {
        queue.async {
            let read = self.rules.read()
            DispatchQueue.main.async { completion(read) }
        }
    }

    /// Saves or clears what Settings holds as it closes, or leaves the store alone, the read and the write in one turn
    /// of the queue, and hands what it did to main, waiting there: a change is acted on, the site's queue stopped,
    /// before the store's next call can read it. Handed on without waiting, a read behind the save could give a turn
    /// the new credentials while the site's queue is still signed in with the old.
    public func applySettings(
        login: String, typedPassword: String, loginFromRead: Bool, then completion: @escaping (SettingsChange) -> Void
    ) {
        queue.async {
            let change = self.rules.applySettingsClose(
                login: login, typedPassword: typedPassword, loginFromRead: loginFromRead
            )
            DispatchQueue.main.sync { completion(change) }
        }
    }
}
