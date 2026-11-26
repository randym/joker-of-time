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
    /// Set when Settings is shown for a screenshot of its Language setting; the view scrolls to it as it appears, or at
    /// once when already open, and clears it.
    @Published var languageScrollPending = false

    /// Current credentials field content, and whether a read that succeeded filled the login. Updated by SettingsView so
    /// we can save on close only when changed.
    private(set) var currentCredentialsUsername: String = ""
    private(set) var currentCredentialsPassword: String = ""
    private(set) var currentLoginFromRead = false
    /// Set by restart() for the close it starts, and taken by that close.
    private var restartOnClose = false

    private override init() {
        super.init()
    }

    func setCurrentCredentials(username: String, password: String, loginFromRead: Bool) {
        currentCredentialsUsername = username
        currentCredentialsPassword = password
        currentLoginFromRead = loginFromRead
    }

    @discardableResult
    func show(focusingCredentials: Bool = false, scrollingToLanguage: Bool = false) -> NSWindow {
        if focusingCredentials {
            credentialsFocusPending = true
        }
        if scrollingToLanguage {
            languageScrollPending = true
        }
        if let w = window {
            NSApp.setActivationPolicy(.regular)
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return w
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
        return window
    }

    /// Closes Settings as its Close button does, its save and sync with it.
    func close() {
        window?.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return true
    }

    /// Only an app bundle can be opened again: `yarn start` runs the bare binary, started again by hand.
    var canRestart: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    /// Closes Settings as the user's close does and relaunches once that close's save has finished: a quit with
    /// Settings open closes no window, and the login and password typed there would be lost.
    func restart() {
        // A screenshot launch is never relaunched: opened again without the capture's arguments, the build would come
        // up as the user's app, reading their settings, syncing with their credentials and registering itself as
        // their login item.
        guard !ScreenshotMode.isOn else {
            AppLogger.info("Settings: Restart now not taken: a screenshot launch is never relaunched")
            return
        }
        restartOnClose = true
        window?.close()
    }

    /// Closing Settings saves or clears the credentials its fields hold, off main. A change replaces whatever the queue
    /// signed in with, and the session read with it: the queue is stopped once, here, and the session reset. Then,
    /// changed or not, a sync when a login and a password are stored, as 1.1.0: asked after the save, it reads it.
    func windowWillClose(_ notification: Notification) {
        let restarting = restartOnClose
        restartOnClose = false
        CredentialsManager.shared.applySettings(
            login: currentCredentialsUsername, typedPassword: currentCredentialsPassword,
            loginFromRead: currentLoginFromRead
        ) { change in
            self.settingsApplied(change)
            if restarting { self.relaunch() }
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

    /// Quits, and a shell opens the bundle again once this process has ended: the launch's single-instance check would
    /// quit a copy opened while this one still runs. A shell that can't start leaves the app running.
    private func relaunch() {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = [
            "-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
            Bundle.main.bundlePath, String(ProcessInfo.processInfo.processIdentifier)
        ]
        do {
            try shell.run()
        } catch {
            AppLogger.error("Settings: restart could not start its shell: \(error)")
            return
        }
        NSApplication.shared.terminate(nil)
    }
}
