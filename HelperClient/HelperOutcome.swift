import Foundation

/// What became of a command, as its completion hears it on main.
public enum HelperOutcome: Equatable {
    /// Done; the timecard the helper read, when it read one.
    case success(Timecard?)
    /// The helper's own error code, with the timecard it read. `authenticationRequired` reaches a caller only when the
    /// helper a re-login just signed in on asks again, or a helper asks after the command's two sign-ins: any other ask
    /// is answered by a re-login.
    case failed(HelperErrorCode, Timecard?)
    /// Clicked, and the sync after it didn't show the punch: it may or may not have landed. Carries the timecard the
    /// punch's own answer read after the click, when it read one, and that sync's own outcome: what it read, or why it
    /// failed.
    indirect case punchUnconfirmed(Timecard?, followUpSync: HelperOutcome)
    /// A re-login was needed and no credentials are stored.
    case credentialsRequired
    /// node could not be started: none set, missing, or not executable.
    case nodeNotFound
    /// The helper hung, died or broke the protocol during the command: what it did is unknown, and a sync comes before
    /// the next command.
    case stateUnknown
    /// stop() came before the command could be carried out.
    case cancelled
}

/// What the queue reports besides each command's outcome, on main.
public enum HelperEvent: Equatable {
    /// The command whose turn it is, or nil once the queue is idle.
    case running(HelperCommand?)
    /// A timecard a response carried, reported before the completion of the command that read it. The queue keeps
    /// none: the app is its one owner.
    case timecard(Timecard)
}

/// The prompt an outcome calls for, named after the app's prompts (Sources/UI/Prompts/), which the app presents.
public enum HelperNotice: Equatable {
    case alreadyClockedIn
    case notClockedIn
    case alreadyClockedOut
    case loginFailed
    case credentialsRequired
    case cannotReachSite
    case nodeNotFound
    case somethingWentWrong
    /// The punch may or may not have landed. No prompt says that yet.
    case punchUnconfirmed
}

extension HelperOutcome {
    /// The one mapping from outcome to notice. Nil when there is nothing to tell: the command was done, or stopped.
    public var notice: HelperNotice? {
        switch self {
        case .success, .cancelled:
            return nil
        case .failed(.alreadyClockedIn, _):
            return .alreadyClockedIn
        case .failed(.notClockedIn, _):
            return .notClockedIn
        case .failed(.alreadyClockedOut, _):
            return .alreadyClockedOut
        case .failed(.invalidCredentials, _):
            return .loginFailed
        case .credentialsRequired:
            return .credentialsRequired
        case .failed(.siteUnreachable, _), .failed(.notFound, _), .failed(.serverError, _), .failed(.timeout, _):
            return .cannotReachSite
        case .nodeNotFound:
            return .nodeNotFound
        case .failed(.unreadableTimecard, _), .failed(.invalidRequest, _), .failed(.unknown, _),
             .failed(.authenticationRequired, _), .failed(.punchUnconfirmed, _), .stateUnknown:
            return .somethingWentWrong
        case .punchUnconfirmed:
            return .punchUnconfirmed
        }
    }
}
