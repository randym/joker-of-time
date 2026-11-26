import AppKit
import AppCore

/// A screenshot launch's side of the capture script (scripts/capture-screenshots.swift): shows the screen the script
/// asks for, every prompt a sample, and answers with its window's number, so the script captures that window and no
/// other; closes what it showed when asked. Started only on a screenshot launch: a normal launch hears none of it.
@MainActor
final class ScreenshotController: NSObject {
    static let shared = ScreenshotController()

    /// Each screen the script can ask for, by the name its image is saved under.
    enum Screen: String {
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

    private override init() {
        super.init()
    }

    /// Listens for the script's requests, then tells it the launch is ready for them.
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
        center.post(name: Self.readyReply, object: nil)
    }

    @objc private func showRequested(_ request: Notification) {
        let name = request.userInfo?["screen"] as? String ?? ""
        guard let screen = Screen(rawValue: name) else {
            AppLogger.info("Screenshot: no screen named \"\(name)\"")
            return
        }
        let window = show(screen)
        AppLogger.info("Screenshot: \(name) shown in window \(window.windowNumber)")
        DistributedNotificationCenter.default().post(
            name: Self.shownReply, object: nil, userInfo: ["screen": name, "windowNumber": window.windowNumber]
        )
    }

    @objc private func closeRequested() {
        PromptPresenter.closeIfOpen()
        AboutWindowController.shared.close()
        SettingsWindowController.shared.close()
    }

    private func show(_ screen: Screen) -> NSWindow {
        switch screen {
        case .settings: return SettingsWindowController.shared.show(scrollingToLanguage: true)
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
}
