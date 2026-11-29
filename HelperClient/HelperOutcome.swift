import Foundation

/// What became of a command, as its completion hears it on main.
public enum HelperOutcome: Equatable {
    /// Done; the timecard the driver read, when it read one.
    case success(Timecard?)
    /// The site's answer as an error code, with the timecard read on the way. `authenticationRequired` reaches a caller
    /// as the turn's own sign-in's answer, or when the site asks for a sign-in again after it; an ask before the turn's
    /// sign-in is answered by signing in.
    case failed(HelperErrorCode, Timecard?)
    /// Punched, and the sync after it didn't show the punch, or a stop cancelled that sync before it ran: the punch may
    /// or may not have landed. Carries the timecard the punch's own answer read after the punch, when it read one, and
    /// that sync's own outcome: what it read, why it failed, or cancelled.
    indirect case punchUnconfirmed(Timecard?, followUpSync: HelperOutcome)
    /// No credentials are stored, so nothing was sent.
    case credentialsRequired
    /// The caller's store couldn't be read, so nothing was sent. Carries the store's message, the one Settings shows.
    case credentialsUnreadable(message: String)
    /// The site refused these credentials before, so nothing was sent: nothing signs in until they are saved again or
    /// cleared (stop()).
    case credentialsRefused
    /// No answer by the deadline, so the driver was discarded: what it did is unknown, and a sync comes before the next
    /// command.
    case stateUnknown
    /// stop() came before the command could be carried out.
    case cancelled
}

/// What the queue reports besides each command's outcome, on main.
public enum HelperEvent: Equatable {
    /// The command whose turn it is, or nil once the queue is idle.
    case running(HelperCommand?)
}

/// The prompt an outcome calls for, named after the app's prompts (Sources/UI/Prompts/), which the app presents.
public enum HelperNotice: Equatable {
    case alreadyClockedIn
    case notClockedIn
    case alreadyClockedOut
    case loginFailed
    case credentialsRequired
    case cannotReachSite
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
        case .failed(.invalidCredentials, _), .credentialsRefused, .credentialsUnreadable:
            return .loginFailed
        case .credentialsRequired:
            return .credentialsRequired
        case .failed(.siteUnreachable, _), .failed(.notFound, _), .failed(.serverError, _), .failed(.timeout, _):
            return .cannotReachSite
        case .failed(.unreadableTimecard, _), .failed(.invalidRequest, _), .failed(.unknown, _),
             .failed(.authenticationRequired, _), .failed(.punchUnconfirmed, _), .stateUnknown:
            return .somethingWentWrong
        case .punchUnconfirmed:
            return .punchUnconfirmed
        }
    }
}
