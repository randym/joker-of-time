import Foundation
import Security
import AppCore
import HelperClient

/// The stored credentials and this Mac's browser id: the keychain in a built app, UserDefaults (dev keys only) in a
/// local one. Every call runs on the store's own serial queue: a read between a save's delete and its add would find
/// nothing, and two first reads of an item 1.1.0 stored would each give it a browser id.
final class CredentialStore: Sendable {
    static let shared = CredentialStore()

    /// What a read found.
    enum Read {
        case stored(HelperCredentials)
        case noneStored
        /// The message is the one Settings shows.
        case failed(message: String)

        var keychainRead: KeychainRead {
            switch self {
            case .stored(let credentials): return .stored(login: credentials.login)
            case .noneStored: return .noneStored
            case .failed(let message): return .failed(message: message)
            }
        }

        var credentials: HelperCredentials? {
            guard case .stored(let credentials) = self else { return nil }
            return credentials
        }
    }

    /// What closing Settings did to the store.
    struct SettingsChange {
        /// What the store holds after it, as read, saved or cleared.
        let read: KeychainRead
        /// Saved or cleared: whatever the queue signed in with is replaced.
        let changed: Bool
        /// A login and a password are stored: 1.1.0 asked the settings-close sync only then, as one without them can
        /// only fail.
        let canSync: Bool
    }

    private enum Change {
        case save(login: String, password: String)
        case clear
    }

    private static let service = "JokerOfTime"
    private static let account = "default"
    private static let devLoginKey = "JokerOfTime.Dev.Username"
    private static let devPasswordKey = "JokerOfTime.Dev.Password"
    private static let devBrowserIDKey = "JokerOfTime.Dev.BrowserID"

    private let queue = DispatchQueue(label: "io.github.randym.JokerOfTime.credentials")
    private let isLocal = AppEnvironment.isLocal

    private init() {}

    /// Reads on the store's queue, waiting for it: call off main.
    func read() -> Read {
        queue.sync { readOnQueue() }
    }

    /// Reads on the store's queue and hands the read to main.
    func read(then completion: @escaping (Read) -> Void) {
        queue.async {
            let read = self.readOnQueue()
            DispatchQueue.main.async { completion(read) }
        }
    }

    /// Saves or clears what Settings holds as it closes, by 1.1.0's rule, the read and the write in one turn of the
    /// queue, and hands what it did to main.
    func applySettings(login: String, typedPassword: String, then completion: @escaping (SettingsChange) -> Void) {
        queue.async {
            let change = self.applySettingsOnQueue(login: login, typedPassword: typedPassword)
            DispatchQueue.main.async { completion(change) }
        }
    }

    private func applySettingsOnQueue(login: String, typedPassword: String) -> SettingsChange {
        let login = login.trimmingCharacters(in: .whitespaces)
        let before = readOnQueue()
        switch Self.change(from: before.credentials, login: login, typedPassword: typedPassword) {
        case nil:
            let stored = before.credentials
            return SettingsChange(
                read: before.keychainRead, changed: false, canSync: stored.map(Self.canSignIn) ?? false
            )
        case .clear:
            deleteOnQueue()
            AppLogger.info("Credentials: cleared")
            return SettingsChange(read: .noneStored, changed: true, canSync: false)
        case .save(let login, let password):
            // The browser id is this Mac's, kept across saves: the recorder knows the Mac by it.
            let browserID = before.credentials?.browserID ?? UUID().uuidString
            let saved = HelperCredentials(login: login, password: password, browserID: browserID)
            guard saveOnQueue(saved) else {
                let message = L10n.string("credentials.error.save_failed")
                return SettingsChange(read: .failed(message: message), changed: false, canSync: false)
            }
            return SettingsChange(read: .stored(login: login), changed: true, canSync: Self.canSignIn(saved))
        }
    }

    /// 1.1.0's rule for closing Settings: a changed login or a typed password saves, keeping the stored password when
    /// none is typed; an empty login with no password to keep clears; anything else changes nothing.
    private static func change(from stored: HelperCredentials?, login: String, typedPassword: String) -> Change? {
        guard stored?.login != login || !typedPassword.isEmpty else { return nil }
        let password = typedPassword.isEmpty ? stored?.password ?? "" : typedPassword
        if login.isEmpty && password.isEmpty { return .clear }
        return .save(login: login, password: password)
    }

    private static func canSignIn(_ credentials: HelperCredentials) -> Bool {
        !credentials.login.isEmpty && !credentials.password.isEmpty
    }

    private func readOnQueue() -> Read {
        isLocal ? readDevStore() : readKeychain()
    }

    private func saveOnQueue(_ credentials: HelperCredentials) -> Bool {
        if isLocal {
            saveToDevStore(credentials)
            return true
        }
        return saveToKeychain(credentials)
    }

    private func deleteOnQueue() {
        if isLocal {
            deleteFromDevStore()
        } else {
            deleteFromKeychain()
        }
    }

    // MARK: - Dev store (UserDefaults; dev only — production must NEVER store credentials in UserDefaults)

    private func readDevStore() -> Read {
        precondition(isLocal, "Production must never read credentials from UserDefaults")
        let defaults = UserDefaults.standard
        guard let login = defaults.string(forKey: Self.devLoginKey), !login.isEmpty,
              let password = defaults.string(forKey: Self.devPasswordKey) else { return .noneStored }
        if let browserID = defaults.string(forKey: Self.devBrowserIDKey) {
            return .stored(HelperCredentials(login: login, password: password, browserID: browserID))
        }
        let browserID = UUID().uuidString
        defaults.set(browserID, forKey: Self.devBrowserIDKey)
        return .stored(HelperCredentials(login: login, password: password, browserID: browserID))
    }

    private func saveToDevStore(_ credentials: HelperCredentials) {
        precondition(isLocal, "Production must never store credentials in UserDefaults")
        let defaults = UserDefaults.standard
        defaults.set(credentials.login, forKey: Self.devLoginKey)
        defaults.set(credentials.password, forKey: Self.devPasswordKey)
        defaults.set(credentials.browserID, forKey: Self.devBrowserIDKey)
        AppLogger.debug("Credentials: saved to dev store for user \(credentials.login)")
    }

    private func deleteFromDevStore() {
        precondition(isLocal, "Production must never store credentials in UserDefaults")
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Self.devLoginKey)
        defaults.removeObject(forKey: Self.devPasswordKey)
        defaults.removeObject(forKey: Self.devBrowserIDKey)
    }

    // MARK: - Keychain (production only)

    /// 1.1.0's item: the password as its data, the login in its generic attribute. The browser id rides in its comment,
    /// so one read gives all three and one delete removes them together.
    private var itemQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
        ]
    }

    private func readKeychain() -> Read {
        var query = itemQuery
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            break
        case errSecItemNotFound:
            return .noneStored
        case errSecMissingEntitlement:
            AppLogger.error("Credentials: Keychain missing entitlement (status=\(status))")
            return .failed(message: L10n.string("credentials.error.not_allowed"))
        default:
            AppLogger.error("Credentials: Keychain read failed (status=\(status))")
            return .failed(message: L10n.string("credentials.error.unavailable"))
        }
        guard let attributes = item as? [String: Any],
              let passwordData = attributes[kSecValueData as String] as? Data,
              let password = String(data: passwordData, encoding: .utf8),
              let loginData = attributes[kSecAttrGeneric as String] as? Data,
              let login = String(data: loginData, encoding: .utf8) else {
            AppLogger.error("Credentials: Keychain item corrupt or unreadable")
            return .failed(message: L10n.string("credentials.error.corrupted"))
        }
        if let browserID = attributes[kSecAttrComment as String] as? String, !browserID.isEmpty {
            return .stored(HelperCredentials(login: login, password: password, browserID: browserID))
        }
        // An item 1.1.0 stored has none: it gets one now, kept from then on. An id made and not kept would change at
        // every turn, so a refused write fails the read.
        let browserID = UUID().uuidString
        let update = [kSecAttrComment as String: browserID]
        let updated = SecItemUpdate(itemQuery as CFDictionary, update as CFDictionary)
        guard updated == errSecSuccess else {
            AppLogger.error("Credentials: Keychain browser id write failed (status=\(updated))")
            return .failed(message: L10n.string("credentials.error.save_failed"))
        }
        return .stored(HelperCredentials(login: login, password: password, browserID: browserID))
    }

    private func saveToKeychain(_ credentials: HelperCredentials) -> Bool {
        deleteFromKeychain()
        var attributes = itemQuery
        attributes[kSecAttrGeneric as String] = Data(credentials.login.utf8)
        attributes[kSecAttrComment as String] = credentials.browserID
        attributes[kSecValueData as String] = Data(credentials.password.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            AppLogger.error("Credentials: Keychain save failed (status=\(status))")
            return false
        }
        AppLogger.debug("Credentials: saved for user \(credentials.login)")
        return true
    }

    private func deleteFromKeychain() {
        SecItemDelete(itemQuery as CFDictionary)
    }
}
