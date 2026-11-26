import Foundation

/// A screenshot launch: the capture script opens the app with `-JokerOfTimeScreenshotMode YES`, and the app shows its
/// screens as samples, asks the site nothing, and leaves the user's credentials, settings and login item alone.
enum ScreenshotMode {
    /// Read from the launch's own arguments, never from a saved key: a key left behind by a capture that died, or
    /// written by any process, would stop the user's own app syncing and prompting.
    static let isOn: Bool = {
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        return (arguments["JokerOfTimeScreenshotMode"] as? String) == "YES"
    }()
}
