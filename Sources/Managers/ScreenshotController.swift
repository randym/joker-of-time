import AppKit
import AppCore

/// A screenshot launch's side of the capture script (scripts/capture-screenshots.swift): shows the screen the script
/// asks for, every prompt a sample, and answers with its window's number, so the script captures that window and no
/// other; closes what it showed when asked, and the menu by itself. Started only on a screenshot launch: a normal
/// launch hears none of it.
@MainActor
final class ScreenshotController: NSObject {
    static let shared = ScreenshotController()

    /// Each screen the script can ask for, by the name its image is saved under.
    enum Screen: String, CaseIterable {
        case menu
        case settings
        case about
        case startWork = "start-work"
        case stopWorkEarly = "stop-work-early"
        case stopWorkOnTime = "stop-work-on-time"
        case stopWorkLate = "stop-work-late"
        case alreadyClockedIn = "already-clocked-in"
        case alreadyClockedOut = "already-clocked-out"
        case notClockedIn = "not-clocked-in"
        case cannotClockOut = "cannot-clock-out"
        case credentialsRequired = "credentials-required"
        case loginFailed = "login-failed"
        case networkOffline = "network-offline"
        case cannotReachSite = "cannot-reach-site"
        case somethingWentWrong = "something-went-wrong"
    }

    private static let showRequest = Notification.Name("JokerOfTimeScreenshotShow")
    private static let closeRequest = Notification.Name("JokerOfTimeScreenshotClose")
    private static let shownReply = Notification.Name("JokerOfTimeScreenshotShown")
    private static let readyReply = Notification.Name("JokerOfTimeScreenshotReady")
    /// How long the menu stays open: past the script's capture, about a second after the answer (half a second for the
    /// first frame, then screencapture), and well inside the 10 s it waits for the screen or the quit after it, which
    /// the app may hear only once the menu has closed.
    private static let menuHoldInterval: TimeInterval = 5

    private override init() {
        super.init()
    }

    /// Listens for the script's requests, then tells it the launch is ready for them, naming the screens it shows: the
    /// script offers to capture again only those.
    func start() {
        let center = DistributedNotificationCenter.default()
        // The app is an agent, rarely the active app, and an inactive app's distributed notifications are held.
        center.addObserver(
            self, selector: #selector(showRequested(_:)), name: Self.showRequest, object: nil,
            suspensionBehavior: .deliverImmediately
        )
        center.addObserver(
            self, selector: #selector(closeRequested), name: Self.closeRequest, object: nil,
            suspensionBehavior: .deliverImmediately
        )
        AppLogger.info("Screenshot: ready for the capture's requests")
        center.post(name: Self.readyReply, object: nil, userInfo: ["screens": Screen.allCases.map(\.rawValue)])
    }

    @objc private func showRequested(_ request: Notification) {
        let name = request.userInfo?["screen"] as? String ?? ""
        guard let screen = Screen(rawValue: name) else {
            AppLogger.info("Screenshot: no screen named \"\(name)\"")
            return
        }
        // The menu is answered by its timer while it is open: showing it returns once it has closed.
        guard let window = show(screen) else { return }
        answer(screen, windowNumber: window.windowNumber)
    }

    @objc private func closeRequested() {
        PromptPresenter.closeIfOpen()
        AboutWindowController.shared.close()
        SettingsWindowController.shared.close()
    }

    /// Tells the script which window the screen is in.
    private func answer(_ screen: Screen, windowNumber: Int) {
        AppLogger.info("Screenshot: \(screen.rawValue) shown in window \(windowNumber)")
        DistributedNotificationCenter.default().post(
            name: Self.shownReply, object: nil, userInfo: ["screen": screen.rawValue, "windowNumber": windowNumber]
        )
    }

    /// The window the screen is shown in; none for the menu, whose window the app does not hold.
    private func show(_ screen: Screen) -> NSWindow? {
        switch screen {
        case .menu:
            showMenu()
            return nil
        case .settings: return SettingsWindowController.shared.show()
        case .about: return StatusItemManager.shared.showAbout()
        case .startWork: return PromptPresenter.present(content: StartWork.self, showing: .sample)
        case .stopWorkEarly: return PromptPresenter.present(content: StopWorkEarly.self, showing: .sample)
        case .stopWorkOnTime: return PromptPresenter.present(content: StopWorkOnTime.self, showing: .sample)
        case .stopWorkLate: return StopWorkLate.present(over: .hoursAndMinutes(hours: 1, minutes: 20), showing: .sample)
        case .alreadyClockedIn: return PromptPresenter.present(content: AlreadyClockedIn.self, showing: .sample)
        case .alreadyClockedOut: return PromptPresenter.present(content: AlreadyClockedOut.self, showing: .sample)
        case .notClockedIn: return PromptPresenter.present(content: NotClockedIn.self, showing: .sample)
        case .cannotClockOut: return PromptPresenter.present(content: CannotClockOut.self, showing: .sample)
        case .credentialsRequired: return PromptPresenter.present(content: CredentialsRequired.self, showing: .sample)
        case .loginFailed: return PromptPresenter.present(content: LoginFailed.self, showing: .sample)
        case .networkOffline: return PromptPresenter.present(content: NetworkOffline.self, showing: .sample)
        case .cannotReachSite: return PromptPresenter.present(content: CannotReachSite.self, showing: .sample)
        case .somethingWentWrong: return PromptPresenter.present(content: SomethingWentWrong.self, showing: .sample)
        }
    }

    /// Opens the menu as a click does and returns once it has closed. While it is open, its tracking keeps the run loop
    /// in the event-tracking mode, where only timers in the common modes fire: the answer and the close come from two.
    private func showMenu() {
        let menu = StatusItemManager.shared.buildMenu()
        let answering = Timer(
            timeInterval: 0.1, target: self, selector: #selector(answerOnceMenuIsOpen(_:)), userInfo: nil, repeats: true
        )
        let closing = Timer(
            timeInterval: Self.menuHoldInterval, target: self, selector: #selector(closeMenu(_:)), userInfo: menu,
            repeats: false
        )
        RunLoop.main.add(answering, forMode: .common)
        RunLoop.main.add(closing, forMode: .common)
        StatusItemManager.shared.showMenu(menu)
        answering.invalidate()
        closing.invalidate()
    }

    @objc private func answerOnceMenuIsOpen(_ timer: Timer) {
        guard let windowNumber = Self.openMenuWindowNumber() else { return }
        timer.invalidate()
        answer(.menu, windowNumber: windowNumber)
    }

    @objc private func closeMenu(_ timer: Timer) {
        (timer.userInfo as? NSMenu)?.cancelTracking()
    }

    /// The open menu's window: the app's own on-screen window at the pop-up menu level, where neither the prompts and
    /// About (the status bar level) nor Settings sit.
    private static func openMenuWindowNumber() -> Int? {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let processIdentifier = ProcessInfo.processInfo.processIdentifier
        let menuWindow = windows.first { window in
            window[kCGWindowOwnerPID as String] as? pid_t == processIdentifier
                && window[kCGWindowLayer as String] as? Int == NSWindow.Level.popUpMenu.rawValue
        }
        return menuWindow?[kCGWindowNumber as String] as? Int
    }
}
