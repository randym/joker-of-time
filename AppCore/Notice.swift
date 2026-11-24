import Foundation
import HelperClient

/// The prompt a command's end calls for, named after the app's prompts: the queue's notice kinds one to one, the
/// offline prompt a failed check calls for, and an unconfirmed punch with the timecard that may show it.
public enum Notice: Equatable {
    case alreadyClockedIn
    case notClockedIn
    case alreadyClockedOut
    case loginFailed
    case credentialsRequired
    case cannotReachSite
    case networkOffline
    case somethingWentWrong
    /// The punch may or may not have landed; the timecard its follow-up sync read, when it read one.
    case punchUnconfirmed(Timecard?)

    /// The queue's notice for the outcome; nil when there is nothing to tell.
    init?(after outcome: HelperOutcome) {
        if case .punchUnconfirmed(_, let followUpSync) = outcome {
            self = .punchUnconfirmed(followUpSync.read)
            return
        }
        guard let kind = outcome.notice else { return nil }
        switch kind {
        case .alreadyClockedIn: self = .alreadyClockedIn
        case .notClockedIn: self = .notClockedIn
        case .alreadyClockedOut: self = .alreadyClockedOut
        case .loginFailed: self = .loginFailed
        case .credentialsRequired: self = .credentialsRequired
        case .cannotReachSite: self = .cannotReachSite
        case .somethingWentWrong: self = .somethingWentWrong
        // Goes with the helper process, once the app speaks to the site itself.
        case .nodeNotFound: return nil
        case .punchUnconfirmed: self = .punchUnconfirmed(nil)
        }
    }
}
