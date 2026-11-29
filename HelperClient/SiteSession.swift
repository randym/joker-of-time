import Foundation

/// Whether the site has the queue signed in, and whether it refused the credentials: one fact for the queue's life, which
/// every turn passes before anything is sent. Kept in memory only, so a launch starts signed out.
enum SiteSession: Equatable {
    /// Nothing signed in since the queue was made or reset.
    case signedOut
    /// The site took a sign-in, and nothing since has said otherwise.
    case signedIn
    /// The site refused these credentials. Nothing is sent until a reset: a refused password posted again may lock the
    /// account. Whether the admin form throttles or locks after a failure is not checked against the real site.
    case refused

    /// What a sign-in's answer says: ok signs in, a refusal refuses, and any other code leaves the session signed out.
    mutating func signInAnswered(_ answer: DriverAnswer) {
        switch answer {
        case .ok:
            self = .signedIn
        case .failed(.invalidCredentials, _):
            self = .refused
        case .failed:
            break
        }
    }

    /// What a command's answer says: the admin form refusing the credentials inside it refuses, and the site asking for a
    /// sign-in signs out.
    mutating func commandAnswered(_ answer: DriverAnswer) {
        switch answer {
        case .failed(.invalidCredentials, _):
            self = .refused
        case .failed(.authenticationRequired, _):
            self = .signedOut
        case .ok, .failed:
            break
        }
    }

    /// The driver was dropped, at a stop (the credentials may have changed) or at a deadline: signed out, which lifts a
    /// refusal.
    mutating func reset() {
        self = .signedOut
    }
}
