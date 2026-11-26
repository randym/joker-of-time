import AppKit
import SwiftUI
import AppCore

// Separate window for Settings so we can show a richer UI than the tiny popover.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    /// Set when Settings is shown for the credentials; the view focuses the login field as it appears, or at once when
    /// already open, and clears it.
    @Published var credentialsFocusPending = false

    /// Current credentials field content, and whether a read that succeeded filled the login. Updated by SettingsView so
    /// we can save on close only when changed.
    private(set) var currentCredentialsUsername: String = ""
    private(set) var currentCredentialsPassword: String = ""
    private(set) var currentLoginFromRead = false

    private override init() {
        super.init()
    }

    func setCurrentCredentials(username: String, password: String, loginFromRead: Bool) {
        currentCredentialsUsername = username
        currentCredentialsPassword = password
        currentLoginFromRead = loginFromRead
    }

    func show(focusingCredentials: Bool = false) {
        if focusingCredentials {
            credentialsFocusPending = true
        }
        if let w = window {
            NSApp.setActivationPolicy(.regular)
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.string("window.settings")
        window.contentViewController = hosting
        window.delegate = self
        window.center()
        window.isReleasedWhenClosed = false
        self.window = window

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return true
    }

    /// Closing Settings saves or clears the credentials its fields hold, off main. A change replaces whatever the queue
    /// signed in with, and the session read with it: the queue is stopped once, here, and the session reset. Then,
    /// changed or not, a sync when a login and a password are stored, as 1.1.0: asked after the save, it reads it.
    func windowWillClose(_ notification: Notification) {
        CredentialsManager.shared.applySettings(
            login: currentCredentialsUsername, typedPassword: currentCredentialsPassword,
            loginFromRead: currentLoginFromRead
        ) { change in
            self.settingsApplied(change)
        }
    }

    private func settingsApplied(_ change: SettingsChange) {
        if change.changed {
            AppLogger.info("Settings: credentials changed on close; the next command signs in afresh")
            AutomationController.shared.stop()
            SessionManager.shared.reset()
        }
        guard change.canSync else {
            AppLogger.info("Settings: closed without a login and a password stored; no sync")
            return
        }
        AppLogger.info("Settings: closed with credentials stored, syncing the timecard")
        AutomationController.shared.requestResync(source: .settingsClose)
    }
}
