import Foundation
import AppCore

/// What the app last learned of the stored credentials, recorded on main from each read, save and clear, for the menu,
/// Settings and About. The credentials themselves are CredentialStore's.
@MainActor
final class CredentialsManager: ObservableObject {
    static let shared = CredentialsManager()

    @Published private(set) var username: String = ""
    @Published private(set) var hasStoredCredentials: Bool = false
    /// The keychain's error from the last read or save, as Settings shows it; nil once one goes through.
    @Published private(set) var keychainErrorMessage: String?

    private init() {}

    /// Reads the store off main at launch, so the menu knows what is stored before a command reads it again.
    func load() {
        CredentialStore.shared.read { self.record($0.keychainRead) }
    }

    /// What a read, a save or a clear found. Call on main.
    func record(_ read: KeychainRead) {
        switch read {
        case .stored(let login):
            username = login
            hasStoredCredentials = true
            keychainErrorMessage = nil
        case .noneStored:
            username = ""
            hasStoredCredentials = false
            keychainErrorMessage = nil
        case .failed(let message):
            keychainErrorMessage = message
        }
    }

    /// Closing Settings: saves or clears what its fields hold off main (CredentialStore), records it, then hands it on.
    func applySettings(
        login: String, typedPassword: String, then completion: @escaping (CredentialStore.SettingsChange) -> Void
    ) {
        CredentialStore.shared.applySettings(login: login, typedPassword: typedPassword) { change in
            self.record(change.read)
            completion(change)
        }
    }
}
