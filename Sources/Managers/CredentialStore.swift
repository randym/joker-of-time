import Foundation
import AppCore

extension CredentialStore {
    /// The app's store: a sample in a screenshot launch; otherwise in the keychain in a built app, in UserDefaults (dev
    /// keys only) in a local one.
    static let shared = CredentialStore(storage: storageForThisLaunch)

    private static var storageForThisLaunch: any CredentialStorage {
        if ScreenshotMode.isOn { return SampleCredentialStorage() }
        return AppEnvironment.isLocal ? DevDefaultsStorage() : KeychainStorage()
    }
}
