import Foundation
import AppCore
import HelperClient

/// The credentials in UserDefaults under dev keys, for a local build only: production must never store them there.
struct DevDefaultsStorage: CredentialStorage {
    private static let loginKey = "JokerOfTime.Dev.Username"
    private static let passwordKey = "JokerOfTime.Dev.Password"
    private static let browserIDKey = "JokerOfTime.Dev.BrowserID"

    func read() -> CredentialItem? {
        precondition(AppEnvironment.isLocal, "Production must never read credentials from UserDefaults")
        let defaults = UserDefaults.standard
        guard let login = defaults.string(forKey: Self.loginKey), !login.isEmpty,
              let password = defaults.string(forKey: Self.passwordKey) else { return nil }
        return CredentialItem(login: login, password: password, browserID: defaults.string(forKey: Self.browserIDKey))
    }

    func add(_ credentials: HelperCredentials) {
        update(login: credentials.login, password: credentials.password)
        writeBrowserID(credentials.browserID)
    }

    func update(login: String, password: String) {
        precondition(AppEnvironment.isLocal, "Production must never store credentials in UserDefaults")
        let defaults = UserDefaults.standard
        defaults.set(login, forKey: Self.loginKey)
        defaults.set(password, forKey: Self.passwordKey)
        AppLogger.verbose("Credentials: saved to dev store for user \(login)")
    }

    func writeBrowserID(_ browserID: String) {
        precondition(AppEnvironment.isLocal, "Production must never store credentials in UserDefaults")
        UserDefaults.standard.set(browserID, forKey: Self.browserIDKey)
    }

    func remove() {
        precondition(AppEnvironment.isLocal, "Production must never store credentials in UserDefaults")
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.loginKey)
        defaults.removeObject(forKey: Self.passwordKey)
        defaults.removeObject(forKey: Self.browserIDKey)
        AppLogger.info("Credentials: cleared")
    }
}
