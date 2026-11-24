import Foundation
import AppCore

extension CredentialStore {
    /// The app's store: in the keychain in a built app, in UserDefaults (dev keys only) in a local one.
    static let shared = CredentialStore(
        storage: AppEnvironment.isLocal ? DevDefaultsStorage() : KeychainStorage()
    )
}
