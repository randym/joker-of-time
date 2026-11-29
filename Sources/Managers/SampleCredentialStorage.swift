import Foundation
import AppCore
import HelperClient

/// A screenshot launch's credentials: a sample login, with a browser id of its own so a read writes nothing, and no
/// write kept. Its images are published, and the user's keychain is never asked, so no keychain prompt reaches a shot.
struct SampleCredentialStorage: CredentialStorage {
    func read() -> CredentialItem? {
        CredentialItem(login: "sample-user", password: "sample-password", browserID: "sample-browser-id")
    }

    func add(_ credentials: HelperCredentials) {}

    func update(login: String, password: String) {}

    func writeBrowserID(_ browserID: String) {}

    func remove() {}
}
