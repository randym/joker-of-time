import Foundation
import HelperClient

/// What brought a sync about. The background ones (startup, wake, the network's return, Settings closing) are retried
/// on a transient answer and may offer Start Work; the user's own Sync and the sync before a stop-work prompt are not.
public enum SyncSource: Equatable, CaseIterable, Sendable {
    case startup
    case wake
    case network
    case settingsClose
    case manual
    case stopWork

    var isBackground: Bool {
        switch self {
        case .startup, .wake, .network, .settingsClose: return true
        case .manual, .stopWork: return false
        }
    }
}

/// A command the app runs: a sync and why, or a punch.
public enum AppCommand: Equatable, Sendable {
    case sync(SyncSource)
    case clockIn
    case clockOut

    public var helperCommand: HelperCommand {
        switch self {
        case .sync: return .sync
        case .clockIn: return .clockIn
        case .clockOut: return .clockOut
        }
    }
}

/// Everything that follows a command's end, for the app to carry out without deciding any of it.
public struct CommandResponse: Equatable {
    /// A command to run again after a transient answer, as an ask of its own.
    public struct Retry: Equatable {
        public let command: AppCommand
        /// The retries run once it runs, which its ask carries.
        public let retriesSoFar: Int
        /// How long to wait before it runs.
        public let delay: TimeInterval
    }

    /// The site's reachability to record, or nil to leave it as it is.
    public let siteReachable: Bool?
    /// The command to run again, or nil for no retry.
    public let retry: Retry?
    /// The prompt to show, or nil.
    public let notice: Notice?
    /// The session state to apply, placed from the latest read the outcome carries; nil when it carries none the app
    /// can place.
    public let state: SessionState?
    /// Whether to offer Start Work, if the state just applied calls for it.
    public let considersStartWork: Bool
}

extension AppCommand {
    /// 1.1.0's backoff: five retries, the last 5 s after the one before.
    static let retryDelays: [TimeInterval] = [1, 1, 2, 3, 5]
    private static let transientCodes: Set<HelperErrorCode> = [.siteUnreachable, .serverError, .timeout]

    /// What follows the queue's outcome for this command alone, after `retriesSoFar` retries of it, its read placed on
    /// `calendar`. A turn's asks are answered together (`CommandAsk.response(to:after:calendar:)`).
    func response(after outcome: HelperOutcome, retriesSoFar: Int, calendar: Calendar) -> CommandResponse {
        let state = outcome.read.flatMap { SessionState($0, calendar: calendar) }
        let answered = outcome.answered(readPlaced: state != nil)
        let retry = retry(after: answered, retriesSoFar: retriesSoFar)
        return CommandResponse(
            // From the outcome as the site gave it: a read the app can't place still came from a site that answered.
            siteReachable: outcome.siteReachability,
            retry: retry,
            // An answer about to be retried tells nobody: a wake with the site down would otherwise put up
            // CannotReachSite at every attempt. 1.1.0 showed one prompt, after the last.
            notice: retry == nil ? notice(after: answered) : nil,
            state: state,
            considersStartWork: considersStartWork(after: answered)
        )
    }

    /// What follows a check that stopped the command before it reached the queue: its notice alone.
    public func response(after failure: CheckFailure) -> CommandResponse {
        CommandResponse(
            siteReachable: nil, retry: nil, notice: notice(after: failure), state: nil, considersStartWork: false
        )
    }

    /// Which ask of a joined turn decides its notice and retry: the user's own, who waits on the answer; then the
    /// stop-work sync, whose end decides a prompt; then a background sync.
    var precedence: Int {
        if isUsersOwn { return 2 }
        return self == .sync(.stopWork) ? 1 : 0
    }

    private func retry(after outcome: HelperOutcome, retriesSoFar: Int) -> CommandResponse.Retry? {
        guard case .sync(let source) = self, source.isBackground,
              case .failed(let code, _) = outcome, Self.transientCodes.contains(code),
              Self.retryDelays.indices.contains(retriesSoFar) else { return nil }
        return CommandResponse.Retry(
            command: self, retriesSoFar: retriesSoFar + 1, delay: Self.retryDelays[retriesSoFar]
        )
    }

    /// 1.1.0 offered Start Work after each background sync that read the timecard, never after the user's own Sync.
    private func considersStartWork(after outcome: HelperOutcome) -> Bool {
        guard case .sync(let source) = self, source.isBackground, case .success = outcome else { return false }
        return true
    }

    /// The user's own Sync, Clock In or Clock Out; the app asks for every other sync: at startup, a wake, the network's
    /// return, Settings closing, and the stop-work sync at the planned end.
    private var isUsersOwn: Bool {
        switch self {
        case .sync(.manual), .clockIn, .clockOut: return true
        case .sync: return false
        }
    }

    /// The outcome's notice, but a refusal held from before only for the user's own ask: the command that met the
    /// refusal told it, and each sync the app asks for would tell it again until the credentials are fixed. A store the
    /// turn couldn't read is told as the checks tell it: the same failure, met a moment later.
    private func notice(after outcome: HelperOutcome) -> Notice? {
        if outcome == .credentialsRefused, !isUsersOwn { return nil }
        if case .credentialsUnreadable = outcome { return notice(after: CheckFailure.keychainFailed) }
        return Notice(after: outcome)
    }

    /// 1.1.0's prompts for a failed check, none after a wake or the network's return: nobody asked for those syncs, and
    /// only the user can fix what these checks find.
    private func notice(after failure: CheckFailure) -> Notice? {
        let nobodyAsked = self == .sync(.wake) || self == .sync(.network)
        switch failure {
        case .offline: return nobodyAsked ? nil : .networkOffline
        case .credentialsRequired: return nobodyAsked ? nil : .credentialsRequired
        case .keychainFailed: return nobodyAsked ? nil : .loginFailed
        }
    }
}

extension HelperOutcome {
    /// The outcome as the app answers it, `readPlaced` when its latest read placed as a state. A read that couldn't be
    /// placed is answered as none: a success that carried it is the contract's unreadable_timecard, since its state
    /// isn't applied and a success would tell nobody; a failure keeps its code without it; an unconfirmed punch's
    /// follow-up sync is answered the same way, so the punch's notice carries no timecard.
    func answered(readPlaced: Bool) -> HelperOutcome {
        guard !readPlaced else { return self }
        switch self {
        case .success(.some):
            return .failed(.unreadableTimecard, nil)
        case .failed(let code, .some):
            return .failed(code, nil)
        case .punchUnconfirmed(let own, let followUpSync):
            return .punchUnconfirmed(own, followUpSync: followUpSync.answered(readPlaced: false))
        case .success(.none), .failed(_, .none), .credentialsRequired, .credentialsRefused, .credentialsUnreadable,
             .stateUnknown, .cancelled:
            return self
        }
    }

    /// Unreachable only when the outcome's notice is CannotReachSite, even when it carries a read from before the step
    /// that failed; reachable when it carries a read, since the site answered it; otherwise unknown. An unconfirmed
    /// punch's is its follow-up sync's: that sync is the latest step, and the punch's own read comes from before it.
    var siteReachability: Bool? {
        if case .punchUnconfirmed(_, let followUpSync) = self { return followUpSync.siteReachability }
        if notice == .cannotReachSite { return false }
        return read == nil ? nil : true
    }

    /// The timecard the outcome carries: a success's, read by its last step; a failure's, read before the step that
    /// failed; an unconfirmed punch's, its follow-up sync's.
    var read: Timecard? {
        switch self {
        case .success(let timecard), .failed(_, let timecard):
            return timecard
        case .punchUnconfirmed(_, let followUpSync):
            return followUpSync.read
        case .credentialsRequired, .credentialsRefused, .credentialsUnreadable, .stateUnknown, .cancelled:
            return nil
        }
    }

    /// The turn's own read of the store, for the app to record as it records the checks': carried only when it failed,
    /// with its message; an unconfirmed punch's, its follow-up sync's.
    public var keychainRead: KeychainRead? {
        switch self {
        case .credentialsUnreadable(let message):
            return .failed(message: message)
        case .punchUnconfirmed(_, let followUpSync):
            return followUpSync.keychainRead
        case .success, .failed, .credentialsRequired, .credentialsRefused, .stateUnknown, .cancelled:
            return nil
        }
    }
}
