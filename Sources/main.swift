import SwiftUI
import AppKit

/// Runs the App the system can. Only macOS 15 and later can keep the Settings scene's window from being restored, and
/// while the app runs from 13 that takes an App of its own: a scene builder's `if #available` takes no else.
@main
enum JokerOfTimeLauncher {
    @MainActor static func main() {
        if #available(macOS 15.0, *) {
            JokerOfTimeApp.main()
        } else {
            JokerOfTimeAppBeforeMacOS15.main()
        }
    }
}

/// A Settings window an earlier build saved open isn't restored at launch.
@available(macOS 15.0, *)
struct JokerOfTimeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        SettingsScene()
            .restorationBehavior(.disabled)
    }
}

struct JokerOfTimeAppBeforeMacOS15: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        SettingsScene()
    }
}

/// The scene SwiftUI's App needs. Settings is the controller's window alone, whose close saves: the scene's own window
/// reaches the screen only when macOS restores one an earlier build saved open, and closes as it appears. The app menu,
/// on screen while the app is regular, opens the controller's window from its Settings item.
struct SettingsScene: Scene {
    var body: some Scene {
        Settings {
            ClosingItsWindow()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(L10n.string("menu.settings")) {
                    SettingsWindowController.shared.show()
                }
                .keyboardShortcut(",")
            }
        }
    }
}

/// Closes the window it is shown in.
private struct ClosingItsWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        WindowClosingView()
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

private final class WindowClosingView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Called with none as the view leaves its window.
        guard let window else { return }
        // On main's next turn: not from inside the window's own setup.
        DispatchQueue.main.async { window.close() }
    }
}

extension Notification.Name {
    static let sessionStateDidChange = Notification.Name("SessionStateDidChange")
    
    // Prompt action events
    static let promptStartWorkClockIn = Notification.Name("PromptStartWorkClockIn")
    static let promptStartWorkDismiss = Notification.Name("PromptStartWorkDismiss")
    static let promptStopWorkClockOut = Notification.Name("PromptStopWorkClockOut")
    static let promptStopWorkKeepWorking = Notification.Name("PromptStopWorkKeepWorking")
    static let promptAlreadyClockedInDismiss = Notification.Name("PromptAlreadyClockedInDismiss")
    static let promptCannotClockOutDismiss = Notification.Name("PromptCannotClockOutDismiss")
    static let promptNotClockedInDismiss = Notification.Name("PromptNotClockedInDismiss")
    static let promptAlreadyClockedOutDismiss = Notification.Name("PromptAlreadyClockedOutDismiss")
    static let promptNetworkOfflineDismiss = Notification.Name("PromptNetworkOfflineDismiss")
    static let promptLoginFailedDismiss = Notification.Name("PromptLoginFailedDismiss")
    static let promptCredentialsRequiredGoToSettings = Notification.Name("PromptCredentialsRequiredGoToSettings")
    static let promptSomethingWentWrongDismiss = Notification.Name("PromptSomethingWentWrongDismiss")
    static let promptCannotReachSiteDismiss = Notification.Name("PromptCannotReachSiteDismiss")
    static let promptPunchUnconfirmedDismiss = Notification.Name("PromptPunchUnconfirmedDismiss")
}

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    
    @objc func applySystemAppearance() {
        let isDark: Bool
        if let global = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain),
           let style = global["AppleInterfaceStyle"] as? String {
            isDark = (style == "Dark")
        } else {
            isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        }
        NSApp.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppLogger.debug("Launch: applicationWillFinishLaunching entered")
        let args = ProcessInfo.processInfo.arguments.joined(separator: " ")
        let envKeys = Array(ProcessInfo.processInfo.environment.keys).sorted().joined(separator: ",")
        AppLogger.debug("Launch: args=\(args)")
        AppLogger.debug("Launch: envKeys=\(envKeys)")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLogger.debug("Launch: applicationDidFinishLaunching entered")
        AppLogger.debug("Launch: window snapshot at didFinish: count=\(NSApp.windows.count)")
        for window in NSApp.windows {
            AppLogger.debug("Launch: window title=\"\(window.title)\" isVisible=\(window.isVisible)")
        }

        // Single instance: if another JokerOfTime is already running, activate it and quit this launch.
        let bundleId = Bundle.main.bundleIdentifier ?? "io.github.randym.JokerOfTime"
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        if let other = running.first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            AppLogger.info("Launch: another instance running, activating it and quitting")
            other.activate(options: .activateIgnoringOtherApps)
            NSApp.terminate(nil)
            return
        }

        applySystemAppearance()
        logLocale()
        DistributedNotificationCenter.default.addObserver(
            self,
            selector: #selector(applySystemAppearance),
            name: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil
        )
        AppLogger.info("Launch: app launched")
        StatusItemManager.shared.setup()
        if !AppEnvironment.isLocal {
            LoginItemManager.shared.setEnabled(AppSettings.shared.runOnLogin)
        }
        NetworkMonitor.shared.start()
        CredentialsManager.shared.load()
        AppLogger.info("Launch: syncing the timecard (startup)")
        AutomationController.shared.requestResync(source: .startup)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(systemDidWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(connectivityChanged(_:)), name: NetworkMonitor.connectivityDidChangeNotification,
            object: nil
        )

        // Screenshot mode: listen for menu, About window, and dialog trigger notifications
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(
            self, selector: #selector(showScreenshotMenu), name: Notification.Name("JokerOfTimeShowScreenshotMenu"),
            object: nil
        )
        distributed.addObserver(
            self, selector: #selector(showScreenshotAbout), name: Notification.Name("JokerOfTimeShowScreenshotAbout"),
            object: nil
        )
        distributed.addObserver(
            self, selector: #selector(showScreenshotDialog(_:)),
            name: Notification.Name("JokerOfTimeShowScreenshotDialog"), object: nil
        )
    }

    @objc private func showScreenshotMenu() {
        guard UserDefaults.standard.bool(forKey: "JokerOfTimeScreenshotMode") else { return }
        StatusItemManager.shared.showMenuForScreenshot()
    }

    @objc private func showScreenshotAbout() {
        guard UserDefaults.standard.bool(forKey: "JokerOfTimeScreenshotMode") else { return }
        StatusItemManager.shared.showAboutForScreenshot()
    }

    @objc private func showScreenshotDialog(_ notification: Notification) {
        guard UserDefaults.standard.bool(forKey: "JokerOfTimeScreenshotMode") else { return }
        guard let dialogKindString = notification.userInfo?["dialogKind"] as? String,
              let dialogKind = SessionManager.ScreenshotDialogKind(rawValue: dialogKindString) else {
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        SessionManager.shared.showScreenshotDialog(dialogKind)
    }

    /// The Mac woke: a sync, its checks deciding whether it can run.
    @objc private func systemDidWake() {
        AppLogger.info("Launch: wake, syncing the timecard")
        AutomationController.shared.requestResync(source: .wake)
    }

    /// The one observer of the network: the fact is recorded before the sync on its return is asked, so that sync's
    /// check reads it.
    @objc private func connectivityChanged(_ note: Notification) {
        guard let connected = note.userInfo?["isConnected"] as? Bool else { return }
        PreflightState.shared.setNetworkConnected(connected)
        guard connected else { return }
        AppLogger.info("Launch: network back online, syncing the timecard")
        AutomationController.shared.requestResync(source: .network)
    }

    private func logLocale() {
        guard AppEnvironment.isLocal else { return }
        let bundle = Bundle.main
        let path = bundle.bundlePath
        let id = bundle.bundleIdentifier ?? "—"
        let preferred = bundle.preferredLocalizations
        let preferredStr = preferred.isEmpty ? "[]" : preferred.joined(separator: ", ")
        let overrides = UserDefaults.standard.array(forKey: "AppleLanguages") as? [String] ?? []
        let overridesStr = overrides.isEmpty ? "none" : overrides.joined(separator: ", ")
        AppLogger.debug("Locale: bundlePath=\(path), bundleId=\(id), preferred=\(preferredStr), AppleLanguages=\(overridesStr)")
        if preferred.first != overrides.first, !overrides.isEmpty {
            AppLogger.debug("Locale: override set but preferred is \(preferredStr); ensure .lproj is in bundle or restart after defaults write.")
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLogger.info("Launch: quit")
        AutomationController.shared.stop()
    }
}

/// Environment (local vs production). Set at build time via build-app.sh; missing file (e.g. swift run) defaults to "local".
enum AppEnvironment {
    static var current: String {
        guard let url = Bundle.main.url(forResource: "environment", withExtension: "txt"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else { return "local" }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    static var isLocal: Bool { current == "local" }
}
