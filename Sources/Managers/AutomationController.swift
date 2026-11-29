import Foundation
import AppCore
import HelperClient

/// Carries every command the app sends the site, from the ask to what its turn's end calls for: the checks, the queue,
/// and the one retry waiting.
@MainActor
final class AutomationController: NSObject {
    static let shared = AutomationController()

    private let queue: HelperQueue<CommandAsk>
    /// The checks run here in the order asked, so commands reach the queue in that order: on the global queue, a Clock
    /// In and a Clock Out pressed in turn could reach it the other way round.
    private let checks = DispatchQueue(label: "io.github.randym.JokerOfTime.checks")
    private var numbering = AskNumbering()
    /// At most one retry waits, with the timer that runs it.
    private var pendingRetry: (retry: CommandResponse.Retry, timer: Timer)?

    private override init() {
        queue = HelperQueue(
            site: .bundled,
            unrecognisedAnswerFile: AppLogger.unrecognisedAnswerFile,
            credentials: { @Sendable in CredentialStore.shared.read() },
            log: { AutomationController.log($0, $1) },
            onEvent: { SessionManager.shared.queueReported($0) }
        )
        super.init()
    }

    /// A sync asked while a retry waits runs in its place and carries its count on: a wake during a startup sync's
    /// backoff runs no second chain of retries.
    func requestResync(source: SyncSource) {
        let retriesSoFar = pendingRetry?.retry.retriesSoFar ?? 0
        cancelPendingRetry()
        ask(.sync(source), retriesSoFar: retriesSoFar)
    }

    func requestClockIn() {
        ask(.clockIn, retriesSoFar: 0)
    }

    func requestClockOut() {
        ask(.clockOut, retriesSoFar: 0)
    }

    /// After the credentials change, and at quit: what waits is answered cancelled, the next command signs in afresh,
    /// no retry waits, and nothing asked before now is queued or carried out.
    func stop() {
        queue.stop()
        cancelPendingRetry()
        numbering.markStop()
    }

    private func ask(_ command: AppCommand, retriesSoFar: Int) {
        // A screenshot launch's one refusal: every command passes here, and a capture must not reach the user's
        // timecard. Refused before the numbering, its asks are never counted.
        guard !ScreenshotMode.isOn else {
            AppLogger.info("Command: \(command) not asked: a screenshot launch asks the site nothing")
            return
        }
        let ask = numbering.ask(command, retriesSoFar: retriesSoFar)
        let networkConnected = PreflightState.shared.networkConnected
        AppLogger.info("Command: ask \(ask.number), \(command), \(retriesSoFar) retries so far")
        checks.async {
            let checked = CommandChecks.run(networkConnected: networkConnected) {
                CredentialStore.shared.read().keychainRead
            }
            DispatchQueue.main.async { self.checked(ask, checked) }
        }
    }

    private func checked(_ ask: CommandAsk, _ checked: CommandChecks) {
        // Asked before the latest stop: never queued, as a punch sent now would land with its outcome dropped. Its
        // read isn't recorded either, as it may be older than the change the stop came with.
        guard numbering.isCurrent(ask) else { return }
        if let read = checked.keychainRead { CredentialsManager.shared.record(read) }
        if let failure = checked.failure {
            AppLogger.info("Command: ask \(ask.number) stopped by its checks: \(failure)")
            carryOut(ask.command.response(after: failure), answering: [ask])
            return
        }
        queue.run(ask.command.helperCommand, for: ask) { [weak self] outcome, callers in
            self?.turnEnded(outcome, heardBy: ask, callers: callers)
        }
    }

    /// Every ask's completion hears the turn; only the one whose ask heads the callers carries it out, and only when
    /// it was asked since the latest stop.
    private func turnEnded(_ outcome: HelperOutcome, heardBy ask: CommandAsk, callers: [CommandAsk]) {
        guard ask.isFirst(of: callers), numbering.isCurrent(ask) else { return }
        AppLogger.info("Command: asks \(callers.map(\.number)) ended: \(outcome)")
        if let read = outcome.keychainRead { CredentialsManager.shared.record(read) }
        carryOut(CommandAsk.response(to: callers, after: outcome, calendar: .current), answering: callers)
    }

    private func carryOut(_ response: CommandResponse, answering callers: [CommandAsk]) {
        if let reachable = response.siteReachable {
            PreflightState.shared.setSiteReachable(reachable)
        }
        SessionManager.shared.turnEnded(response, answering: callers)
        replacePendingRetry(with: response.retry)
        if let notice = response.notice {
            NoticePrompt.present(notice)
        }
    }

    private func replacePendingRetry(with retry: CommandResponse.Retry?) {
        cancelPendingRetry()
        guard let retry else { return }
        let timer = Timer.scheduledTimer(
            timeInterval: retry.delay, target: self, selector: #selector(runPendingRetry), userInfo: nil, repeats: false
        )
        pendingRetry = (retry, timer)
    }

    private func cancelPendingRetry() {
        pendingRetry?.timer.invalidate()
        pendingRetry = nil
    }

    @objc private func runPendingRetry() {
        guard let retry = pendingRetry?.retry else { return }
        pendingRetry = nil
        ask(retry.command, retriesSoFar: retry.retriesSoFar)
    }

    /// The queue's lines, logged from its own thread and the driver's.
    nonisolated private static func log(_ level: HelperLogLevel, _ message: String) {
        switch level {
        case .error: AppLogger.error("Queue: \(message)")
        case .info: AppLogger.info("Queue: \(message)")
        case .verbose: AppLogger.verbose("Queue: \(message)")
        }
    }
}
