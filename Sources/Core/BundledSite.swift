import Foundation
import HelperClient

extension SiteAddresses {
    /// Where King of Time is for this build, from the site.json the build writes into the bundle. The build stops
    /// without one, so only a hand-made bundle lacks it: the app stops at launch with the reason rather than make an
    /// address up.
    static let bundled: SiteAddresses = {
        guard let file = Bundle.main.url(forResource: "site", withExtension: "json") else {
            AppLogger.error("Site: the bundle has no site.json")
            fatalError("the bundle has no site.json")
        }
        do {
            return try SiteAddresses(contentsOf: file)
        } catch {
            AppLogger.error("Site: site.json can't be used: \(error)")
            fatalError("site.json can't be used: \(error)")
        }
    }()
}
