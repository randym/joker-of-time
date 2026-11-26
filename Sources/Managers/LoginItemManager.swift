import Foundation
import ServiceManagement

/// Manages "run at login" behavior via SMAppService.mainApp.
final class LoginItemManager {
    static let shared = LoginItemManager()

    private init() {}

    func setEnabled(_ enabled: Bool) {
        // A screenshot launch runs the repo's build, and the login item is the user's: registered, that build would
        // replace their app at login, so a capture neither registers nor removes it.
        guard !ScreenshotMode.isOn else { return }
        guard #available(macOS 13.0, *) else {
            AppLogger.error("LoginItem: run-on-login requires macOS 13 or later")
            return
        }
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            AppLogger.info("LoginItem: setEnabled=\(enabled) succeeded")
        } catch {
            AppLogger.error("LoginItem: failed to setEnabled=\(enabled): \(error.localizedDescription)")
        }
    }
}

