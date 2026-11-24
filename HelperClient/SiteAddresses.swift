import Foundation

/// Where King of Time is for this build: the recorder, which takes the sign-in and the punches; the admin side, which
/// shows the timecard; and the login host, where the admin side sends its sign-in form. And the one rule for every
/// address anything is sent to.
public struct SiteAddresses {
    public let recorder: URL
    public let admin: URL
    public let login: URL
    /// Where the recorder's own script posts: the recorder page's origin and the gateway's path.
    let gateway: URL
    /// The three addresses' origins: nothing is sent anywhere else.
    private let origins: Set<String>

    /// Why the configured site can't be used. Never answered with a default: a build that names no site says so.
    public enum ConfigurationError: Error, Equatable {
        /// The file can't be read as a JSON object.
        case unreadable
        /// The file names no address under the key.
        case missing(key: String)
        /// The address under the key has no scheme or no host.
        case notAnAddress(key: String)
        /// The address under the key is not https, and the site is not all on this machine (http is taken only when
        /// all three addresses are, for the mock): an http address beside an https one is refused under its own key.
        case refused(key: String)
    }

    private static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]
    private static let defaultPorts = ["https": 443, "http": 80]

    public init(recorder: URL, admin: URL, login: URL) throws {
        guard let gateway = URL(string: "/gateway/bprgateway", relativeTo: recorder)?.absoluteURL else {
            throw ConfigurationError.notAnAddress(key: "recorder")
        }
        let configured = [("recorder", recorder), ("admin", admin), ("login", login)]
        let siteOnThisMachine = configured.allSatisfy { SiteAddresses.isOnThisMachine($0.1) }
        for (key, address) in configured {
            guard address.scheme != nil, address.host != nil else { throw ConfigurationError.notAnAddress(key: key) }
            guard SiteAddresses.isSecure(address, siteOnThisMachine: siteOnThisMachine) else {
                throw ConfigurationError.refused(key: key)
            }
        }
        self.recorder = recorder
        self.admin = admin
        self.login = login
        self.gateway = gateway
        origins = Set(configured.compactMap { SiteAddresses.origin(of: $0.1) })
    }

    /// The file the build writes for the app: `{"recorder": "<address>", "admin": "<address>", "login": "<address>"}`.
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
            admin: SiteAddresses.address(under: "admin", in: addresses),
            login: SiteAddresses.address(under: "login", in: addresses)
        )
    }

    /// Whether anything may be sent to the address: the password, the session and the punch each cross one. Only to
    /// the origin of an address configured: a served link, a form's action or a redirect to any other host, https or
    /// not, would carry them there.
    func allows(_ address: URL) -> Bool {
        SiteAddresses.origin(of: address).map(origins.contains) ?? false
    }

    /// https, or http while the whole site configured is on this machine, as only the mock is: a production site
    /// configured over http would hand everything over in the clear.
    private static func isSecure(_ address: URL, siteOnThisMachine: Bool) -> Bool {
        switch address.scheme?.lowercased() {
        case "https": return true
        case "http": return siteOnThisMachine
        default: return false
        }
    }

    /// scheme://host:port, as a browser compares origins, the scheme's own port filled in when none is given.
    private static func origin(of address: URL) -> String? {
        guard let scheme = address.scheme?.lowercased(), let host = address.host?.lowercased(),
              let port = address.port ?? defaultPorts[scheme] else { return nil }
        return "\(scheme)://\(host):\(port)"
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
