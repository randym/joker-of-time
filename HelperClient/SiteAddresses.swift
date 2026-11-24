import Foundation

/// Where King of Time is for this build: the recorder, which takes the sign-in and the punches, and the admin side,
/// which shows the timecard; and the one rule for every address anything is sent to.
public struct SiteAddresses {
    public let recorder: URL
    public let admin: URL
    /// Where the recorder's own script posts: the recorder page's origin and the gateway's path.
    let gateway: URL

    /// Why the configured site can't be used. Never answered with a default: a build that names no site says so.
    public enum ConfigurationError: Error, Equatable {
        /// The file can't be read as a JSON object.
        case unreadable
        /// The file names no address under the key.
        case missing(key: String)
        /// The address under the key has no scheme or no host.
        case notAnAddress(key: String)
        /// The address under the key is neither https nor, for the mock, on this machine.
        case refused(key: String)
    }

    private static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]

    public init(recorder: URL, admin: URL) throws {
        guard let gateway = URL(string: "/gateway/bprgateway", relativeTo: recorder)?.absoluteURL else {
            throw ConfigurationError.notAnAddress(key: "recorder")
        }
        self.recorder = recorder
        self.admin = admin
        self.gateway = gateway
        for (key, address) in [("recorder", recorder), ("admin", admin)] {
            guard address.scheme != nil, address.host != nil else { throw ConfigurationError.notAnAddress(key: key) }
            guard allows(address) else { throw ConfigurationError.refused(key: key) }
        }
    }

    /// The file the build writes for the app: `{"recorder": "<address>", "admin": "<address>"}`.
    public init(contentsOf file: URL) throws {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        } catch {
            throw ConfigurationError.unreadable
        }
        guard let addresses = object as? [String: Any] else { throw ConfigurationError.unreadable }
        try self.init(
            recorder: SiteAddresses.address(under: "recorder", in: addresses),
            admin: SiteAddresses.address(under: "admin", in: addresses)
        )
    }

    /// Whether anything may be sent to the address: the password, the session and the punch each cross one. https,
    /// or http to this machine while the site configured is itself on this machine, as only the mock is: a site
    /// redirected to this machine over http is refused like any other.
    func allows(_ address: URL) -> Bool {
        switch address.scheme?.lowercased() {
        case "https":
            return true
        case "http":
            return [address, recorder, admin].allSatisfy(SiteAddresses.isOnThisMachine)
        default:
            return false
        }
    }

    private static func isOnThisMachine(_ address: URL) -> Bool {
        address.host.map { loopbackHosts.contains($0.lowercased()) } ?? false
    }

    private static func address(under key: String, in addresses: [String: Any]) throws -> URL {
        guard let value = addresses[key] as? String else { throw ConfigurationError.missing(key: key) }
        guard let address = URL(string: value) else { throw ConfigurationError.notAnAddress(key: key) }
        return address
    }
}
