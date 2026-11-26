import Foundation
import AppKit
import AppCore
import HelperClient

/// The day's session as the latest read placed it, the stop-work prompting on it, and Start Work. Each command's end is
/// carried out here as its response says; the menu, the tooltip and About read the state.
@MainActor
final class SessionManager: NSObject, ObservableObject {
    static let shared = SessionManager()

    /// The state the latest response carried: nil until one has, and again after the credentials change.
    @Published private(set) var sessionState: SessionState?
    /// A command's turn has come: the queue's running event.
    @Published private(set) var isCommandRunning: Bool = false
    /// The day type the latest read showed, kept across launches; used for About.
    @Published private(set) var lastKnownIsWorkingDay: Bool?

    var isWorking: Bool { sessionState?.isWorking ?? false }
    var clockInTime: Date? { sessionState?.clockedInAt }
    var clockedOutTime: Date? { sessionState?.clockedOutAt }
    /// Clocked out today: no clock-in again until the next day.
    var isDoneForTheDay: Bool { sessionState?.isDoneForTheDay ?? false }

    /// Dev and production must not share: each uses its own key so settings/user data never leak between builds.
    private static var lastKnownWorkingDayKey: String { AppEnvironment.isLocal ? "JOTLastKnownWorkingDay.Dev" : "JOTLastKnownWorkingDay" }
    private static let startWorkRePromptInterval: TimeInterval = 15 * 60

    private var stopWorkPrompting = StopWorkPrompting()
    private var stopTimer: Timer?
    private var nagTimer: Timer?
    private var startWorkRePromptTimer: Timer?

    private override init() {
        lastKnownIsWorkingDay = UserDefaults.standard.object(forKey: Self.lastKnownWorkingDayKey) as? Bool
        super.init()
        observePrompts()
    }

    /// Rich status for About dialog: working day + clock state (from last time card fetch).
    var aboutStatusText: String {
        if isCommandRunning {
            return L10n.string("status.fetching")
        }
        if isDoneForTheDay {
            if let working = lastKnownIsWorkingDay, working {
                return L10n.string("status.working_day_done")
            }
            return L10n.string("status.done_for_day")
        }
        let clockState = isWorking ? L10n.string("status.clocked_in") : L10n.string("status.not_clocked_in")
        if let working = lastKnownIsWorkingDay {
            if working {
                return isWorking ? L10n.string("status.working_day_clocked_in") : L10n.string("status.working_day_not_clocked_in")
            } else {
                return isWorking ? L10n.string("status.non_working_day_clocked_in") : L10n.string("status.non_working_day_not_clocked_in")
            }
        }
        return L10n.string("status.day_type_not_fetched", clockState)
    }

    // MARK: - A command's end

    /// A turn ended, or a check stopped its command: the state it carries is applied, each sync it answered ends its
    /// stop-work part in the order asked, and Start Work is offered when the response considers it.
    func turnEnded(_ response: CommandResponse, answering callers: [CommandAsk]) {
        if let state = response.state {
            apply(state)
        }
        for case .sync(let source) in callers.map(\.command) {
            let prompt = stopWorkPrompting.syncEnded(
                source, state: response.state, workday: AppSettings.shared.workDuration, now: Date()
            )
            if let prompt {
                present(prompt)
            }
        }
        if response.considersStartWork, sessionState?.offersStartWork == true {
            StartWork.present()
        }
    }

    /// The queue's running event: whose turn it is, nil once idle.
    func queueReported(_ event: HelperEvent) {
        switch event {
        case .running(let command):
            isCommandRunning = command != nil
        }
        NotificationCenter.default.post(name: .sessionStateDidChange, object: nil)
    }

    /// The credentials changed: the held session is the replaced account's, so it goes, with its timers and any open
    /// prompt. A stop-work sync asked before is dropped with its end, so the prompting starts afresh.
    func reset() {
        sessionState = nil
        stopWorkPrompting = StopWorkPrompting()
        stopTimer?.invalidate()
        stopTimer = nil
        nagTimer?.invalidate()
        nagTimer = nil
        startWorkRePromptTimer?.invalidate()
        startWorkRePromptTimer = nil
        PromptPresenter.closeIfOpen()
        NotificationCenter.default.post(name: .sessionStateDidChange, object: nil)
        AppLogger.info("Session: credentials changed — state, timers and prompt cleared")
    }

    /// The planned hours changed: the stop timer moves to the new end, or the prompt comes due when it is past.
    func workdayChanged() {
        guard isWorking else { return }
        armStopTimer()
        if stopTimer == nil {
            stopWorkDue()
        }
    }

    private func apply(_ state: SessionState) {
        sessionState = state
        lastKnownIsWorkingDay = state.isWorkingDay
        UserDefaults.standard.set(state.isWorkingDay, forKey: Self.lastKnownWorkingDayKey)
        armStopTimer()
        if !state.isWorking {
            nagTimer?.invalidate()
            nagTimer = nil
        }
        NotificationCenter.default.post(name: .sessionStateDidChange, object: nil)
    }

    /// The stop-work prompt comes due at the planned end. An end already past is decided by the sync that read it.
    private func armStopTimer() {
        stopTimer?.invalidate()
        stopTimer = nil
        guard let plannedEnd = sessionState?.plannedEnd(workday: AppSettings.shared.workDuration),
              plannedEnd > Date() else { return }
        stopTimer = Timer.scheduledTimer(
            timeInterval: plannedEnd.timeIntervalSinceNow, target: self, selector: #selector(stopWorkDue),
            userInfo: nil, repeats: false
        )
    }

    /// The planned end came, the nag fired or the hours moved the end past: one stop-work sync, unless one is pending,
    /// whose read decides the prompt.
    @objc private func stopWorkDue() {
        guard stopWorkPrompting.promptDue() else { return }
        AutomationController.shared.requestResync(source: .stopWork)
    }

    /// The nag fired: the interval after Keep working is over, whatever the clock says, and the prompt comes due.
    @objc private func nagFired() {
        stopWorkPrompting.nagFired()
        stopWorkDue()
    }

    private func present(_ prompt: StopWorkPrompt) {
        switch prompt {
        case .early: StopWorkEarly.present()
        case .onTime: StopWorkOnTime.present()
        case .late(let over): StopWorkLate.present(over: over)
        }
    }

    // MARK: - Prompt buttons

    private func observePrompts() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(startWorkClockIn), name: .promptStartWorkClockIn, object: nil)
        center.addObserver(self, selector: #selector(startWorkDismissed), name: .promptStartWorkDismiss, object: nil)
        center.addObserver(self, selector: #selector(stopWorkClockOut), name: .promptStopWorkClockOut, object: nil)
        center.addObserver(self, selector: #selector(stopWorkKeepWorking), name: .promptStopWorkKeepWorking, object: nil)
        center.addObserver(
            self, selector: #selector(openSettingsAtCredentials), name: .promptCredentialsRequiredGoToSettings,
            object: nil
        )
        center.addObserver(self, selector: #selector(openSettingsAtCredentials), name: .promptLoginFailedDismiss, object: nil)
        center.addObserver(self, selector: #selector(openSettings), name: .promptCannotReachSiteDismiss, object: nil)
    }

    @objc private func startWorkClockIn() {
        AppLogger.info("User: Start Work — Yes")
        StatusItemManager.lastModalDismissTime = Date()
        if isWorking {
            AppLogger.debug("Session: already clocked in today, skipping duplicate clock-in")
            return
        }
        AutomationController.shared.requestClockIn()
    }

    @objc private func startWorkDismissed() {
        AppLogger.info("User: Start Work — No")
        StatusItemManager.lastModalDismissTime = Date()
        startWorkRePromptTimer?.invalidate()
        startWorkRePromptTimer = Timer.scheduledTimer(
            timeInterval: Self.startWorkRePromptInterval, target: self, selector: #selector(rePromptStartWork),
            userInfo: nil, repeats: false
        )
    }

    /// Asked again 15 minutes after No, as 1.1.0, while the state still offers it.
    @objc private func rePromptStartWork() {
        startWorkRePromptTimer = nil
        guard sessionState?.offersStartWork == true else { return }
        StartWork.present()
    }

    @objc private func stopWorkClockOut() {
        AppLogger.info("User: Stop Work — Yes, clock out")
        StatusItemManager.lastModalDismissTime = Date()
        AutomationController.shared.requestClockOut()
    }

    /// Keep working, by its button or by the prompt's close button. Past the planned end the prompt comes due again
    /// every 15 minutes until clocked out, as 1.1.0's nag, and no other sync prompts before the next.
    @objc private func stopWorkKeepWorking() {
        AppLogger.info("User: Stop Work — No, keep working")
        StatusItemManager.lastModalDismissTime = Date()
        let workday = AppSettings.shared.workDuration
        guard stopWorkPrompting.keptWorking(state: sessionState, workday: workday, now: Date()) else { return }
        nagTimer?.invalidate()
        nagTimer = Timer.scheduledTimer(
            timeInterval: StopWorkPrompting.nagInterval, target: self, selector: #selector(nagFired), userInfo: nil,
            repeats: true
        )
    }

    @objc private func openSettingsAtCredentials() {
        SettingsWindowController.shared.show(focusingCredentials: true)
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show()
    }

    // MARK: - Local-only test alerts

    /// Kinds of alerts that can be shown from the Develop menu for testing. Only honored when `AppEnvironment.isLocal`.
    enum TestAlertKind: String, CaseIterable {
        case networkOffline
        case cannotReachSite
        case loginFailed
        case somethingWrong
        case alreadyClockedIn
        case guardClockOutNotClockedIn
        case guardClockOutAlreadyClockedOut
        case startWorkPrompt
        /// Clock-out dialog when under planned hours (e.g. "Clock out now? … about 1h 0m remaining").
        case stopWorkEarlyPrompt
        /// Clock-out dialog when workday time is just met ("You have reached your planned work limit").
        case stopWorkMetLimitPrompt
        /// Clock-out dialog when over planned hours / 15 min nag, with a sample amount ("Over by 1h 20m").
        case stopWorkOverLimitPrompt
        /// A punch the sync after it didn't show, with a sample timecard line.
        case punchUnconfirmed
    }

    /// Show a specific alert for testing. No-op when not in local environment.
    func showTestAlert(_ kind: TestAlertKind) {
        guard AppEnvironment.isLocal else { return }
        switch kind {
        case .networkOffline: NetworkOffline.present()
        case .cannotReachSite: CannotReachSite.present()
        case .loginFailed: LoginFailed.present()
        case .somethingWrong: SomethingWentWrong.present()
        case .alreadyClockedIn: AlreadyClockedIn.present()
        case .guardClockOutNotClockedIn: NotClockedIn.present()
        case .guardClockOutAlreadyClockedOut: AlreadyClockedOut.present()
        case .startWorkPrompt: StartWork.present()
        case .stopWorkEarlyPrompt: PromptPresenter.present(content: StopWorkEarly.self, showing: .sample)
        case .stopWorkMetLimitPrompt: PromptPresenter.present(content: StopWorkOnTime.self, showing: .sample)
        case .stopWorkOverLimitPrompt:
            StopWorkLate.present(over: .hoursAndMinutes(hours: 1, minutes: 20), showing: .sample)
        case .punchUnconfirmed:
            PromptPresenter.present(
                content: PunchUnconfirmed.self, detail: L10n.string("alert.punch_unconfirmed.timecard", "09:00", "—")
            )
        }
    }

    // MARK: - Screenshot mode (production-compatible)

    /// Screenshot dialog kinds that can be triggered for screenshot capture.
    enum ScreenshotDialogKind: String, CaseIterable {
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

    /// Show a dialog for screenshot capture, as a sample: its answers go nowhere. Works in production when screenshot
    /// mode is enabled.
    func showScreenshotDialog(_ kind: ScreenshotDialogKind) {
        guard ScreenshotMode.isOn else { return }
        switch kind {
        case .startWork: PromptPresenter.present(content: StartWork.self, showing: .sample)
        case .stopWorkEarly: PromptPresenter.present(content: StopWorkEarly.self, showing: .sample)
        case .stopWorkOnTime: PromptPresenter.present(content: StopWorkOnTime.self, showing: .sample)
        case .stopWorkLate: StopWorkLate.present(over: .hoursAndMinutes(hours: 1, minutes: 20), showing: .sample)
        case .alreadyClockedIn: PromptPresenter.present(content: AlreadyClockedIn.self, showing: .sample)
        case .alreadyClockedOut: PromptPresenter.present(content: AlreadyClockedOut.self, showing: .sample)
        case .notClockedIn: PromptPresenter.present(content: NotClockedIn.self, showing: .sample)
        case .cannotClockOut: PromptPresenter.present(content: CannotClockOut.self, showing: .sample)
        case .credentialsRequired: PromptPresenter.present(content: CredentialsRequired.self, showing: .sample)
        case .loginFailed: PromptPresenter.present(content: LoginFailed.self, showing: .sample)
        case .networkOffline: PromptPresenter.present(content: NetworkOffline.self, showing: .sample)
        case .cannotReachSite: PromptPresenter.present(content: CannotReachSite.self, showing: .sample)
        case .somethingWentWrong: PromptPresenter.present(content: SomethingWentWrong.self, showing: .sample)
        }
    }
}
