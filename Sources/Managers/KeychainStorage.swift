import Foundation
import Security
import AppCore
import HelperClient

/// The credentials in the keychain, in 1.1.0's item: the password as its data, the login in its generic attribute. The
/// browser id rides in its comment, so one read gives all three and one delete removes them together.
struct KeychainStorage: CredentialStorage {
    private static let service = "JokerOfTime"
    private static let account = "default"

    private var itemQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
        ]
    }

    func read() throws(CredentialStorageFailure) -> CredentialItem? {
        var query = itemQuery
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            break
        case errSecItemNotFound:
            return nil
        case errSecMissingEntitlement:
            AppLogger.error("Credentials: Keychain missing entitlement (status=\(status))")
            throw CredentialStorageFailure(message: L10n.string("credentials.error.not_allowed"))
        default:
            AppLogger.error("Credentials: Keychain read failed (status=\(status))")
            throw CredentialStorageFailure(message: L10n.string("credentials.error.unavailable"))
        }
        guard let attributes = item as? [String: Any],
              let passwordData = attributes[kSecValueData as String] as? Data,
              let password = String(data: passwordData, encoding: .utf8),
              let loginData = attributes[kSecAttrGeneric as String] as? Data,
              let login = String(data: loginData, encoding: .utf8) else {
            AppLogger.error("Credentials: Keychain item corrupt or unreadable")
            throw CredentialStorageFailure(message: L10n.string("credentials.error.corrupted"))
        }
        let comment = attributes[kSecAttrComment as String] as? String ?? ""
        return CredentialItem(login: login, password: password, browserID: comment.isEmpty ? nil : comment)
    }

    func add(_ credentials: HelperCredentials) throws(CredentialStorageFailure) {
        var attributes = itemQuery
        attributes[kSecAttrGeneric as String] = Data(credentials.login.utf8)
        attributes[kSecAttrComment as String] = credentials.browserID
        attributes[kSecValueData as String] = Data(credentials.password.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else {
            AppLogger.error("Credentials: Keychain save failed (status=\(status))")
            throw Self.writeRefused
        }
        AppLogger.verbose("Credentials: saved for user \(credentials.login)")
    }

    func update(login: String, password: String) throws(CredentialStorageFailure) {
        let changes = [kSecAttrGeneric as String: Data(login.utf8), kSecValueData as String: Data(password.utf8)]
        let status = SecItemUpdate(itemQuery as CFDictionary, changes as CFDictionary)
        guard status == errSecSuccess else {
            AppLogger.error("Credentials: Keychain save failed (status=\(status))")
            throw Self.writeRefused
        }
        AppLogger.verbose("Credentials: saved for user \(login)")
    }

    func writeBrowserID(_ browserID: String) throws(CredentialStorageFailure) {
        let update = [kSecAttrComment as String: browserID]
        let status = SecItemUpdate(itemQuery as CFDictionary, update as CFDictionary)
        guard status == errSecSuccess else {
            AppLogger.error("Credentials: Keychain browser id write failed (status=\(status))")
            throw Self.writeRefused
        }
    }

    /// Gone only when the delete is taken and a read after it finds nothing, as 1.1.0 read back: an item still there is
    /// signed in with again at the next launch.
    func remove() throws(CredentialStorageFailure) {
        let status = SecItemDelete(itemQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            AppLogger.error("Credentials: Keychain delete failed (status=\(status))")
            throw Self.writeRefused
        }
        guard try read() == nil else {
            AppLogger.error("Credentials: Keychain item still there after its delete")
            throw Self.writeRefused
        }
        AppLogger.info("Credentials: cleared")
    }

    /// Any change the keychain refuses, as Settings says it.
    private static var writeRefused: CredentialStorageFailure {
        CredentialStorageFailure(message: L10n.string("credentials.error.save_failed"))
    }
}
