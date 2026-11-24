import XCTest
@testable import HelperClient

/// Where the site is, and the one rule for every address anything is sent to (requirements 11 and 18).
final class SiteAddressesTests: XCTestCase {
    /// Anything is sent only to the origin of an address configured, each https, or http to this machine while the
    /// whole site is on it, as the mock is. The password, the session and the punch cross every address: a link, a
    /// form's action or a redirect to any other host, https or not, would carry them there, and a production site
    /// configured over http would hand them over in the clear.
    func testOnlyTheConfiguredOriginsAreAllowed() throws {
        let production = try SiteAddresses(
            recorder: URL(string: "https://s2.kingtime.jp/independent/recorder2/personal/")!,
            admin: URL(string: "https://s3.ta.kingoftime.jp/admin")!,
            login: URL(string: "https://login.ta.kingoftime.jp/admin")!
        )
        let mock = try SiteAddresses(
            recorder: URL(string: "http://127.0.0.1:4301/recorder/")!, admin: URL(string: "http://127.0.0.1:4301/admin")!,
            login: URL(string: "http://localhost:4301/admin")!
        )

        XCTAssertTrue(production.allows(URL(string: "https://login.ta.kingoftime.jp:443/admin/0123?k=v")!))
        XCTAssertFalse(production.allows(URL(string: "https://elsewhere.kingoftime.jp/admin")!))
        XCTAssertFalse(production.allows(URL(string: "https://s3.ta.kingoftime.jp:8443/admin")!))
        XCTAssertFalse(production.allows(URL(string: "http://login.ta.kingoftime.jp/admin")!))
        XCTAssertFalse(production.allows(URL(string: "http://127.0.0.1:4301/admin")!))
        XCTAssertTrue(mock.allows(URL(string: "http://localhost:4301/admin")!))
        XCTAssertFalse(mock.allows(URL(string: "https://127.0.0.2:4301/admin")!))
        XCTAssertFalse(mock.allows(URL(string: "ftp://127.0.0.1/admin")!))
        XCTAssertThrowsError(try SiteAddresses(
            recorder: URL(string: "http://127.0.0.1:4301/recorder/")!, admin: URL(string: "https://s3.ta.kingoftime.jp/admin")!,
            login: URL(string: "https://login.ta.kingoftime.jp/admin")!
        )) { XCTAssertEqual($0 as? SiteAddresses.ConfigurationError, .refused(key: "recorder")) }
    }

    /// The site is read from the build's file, never defaulted: a file missing, unreadable, or naming no address under
    /// a key is an error. A default would send the password to a site the build never named.
    func testTheSiteIsReadFromTheBuildsFileAndNeverDefaulted() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func read(_ contents: String?) throws -> SiteAddresses {
            let file = folder.appendingPathComponent(UUID().uuidString + ".json")
            if let contents = contents { try Data(contents.utf8).write(to: file) }
            return try SiteAddresses(contentsOf: file)
        }
        func error(_ contents: String?) -> SiteAddresses.ConfigurationError? {
            do {
                _ = try read(contents)
                return nil
            } catch {
                return error as? SiteAddresses.ConfigurationError
            }
        }

        XCTAssertEqual(error(nil), .unreadable)
        XCTAssertEqual(error("not json"), .unreadable)
        XCTAssertEqual(error(#"{"recorder": "https://recorder.example/"}"#), .missing(key: "admin"))
        XCTAssertEqual(error(#"{"recorder": "https://recorder.example/", "admin": "https://admin.example/"}"#), .missing(key: "login"))
        XCTAssertEqual(
            error(#"{"recorder": "https://recorder.example/", "admin": "admin", "login": "https://login.example/"}"#),
            .notAnAddress(key: "admin")
        )
        let site = try read(
            #"{"recorder": "https://recorder.example:8443/personal/?k=v", "admin": "https://admin.example/admin", "login": "https://login.example/admin"}"#
        )
        XCTAssertEqual(site.recorder.absoluteString, "https://recorder.example:8443/personal/?k=v")
        XCTAssertEqual(site.admin.absoluteString, "https://admin.example/admin")
        XCTAssertEqual(site.login.absoluteString, "https://login.example/admin")
        XCTAssertEqual(site.gateway.absoluteString, "https://recorder.example:8443/gateway/bprgateway", "the recorder's origin")
    }
}
