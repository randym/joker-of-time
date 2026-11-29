import Foundation

/// Why a step with the site failed: the one kind every part of the driver throws, and the pipeline alone turns into an
/// error code. Each describes itself for the log, naming no address and no value.
enum SiteFailure: Error, Equatable, CustomStringConvertible {
    /// No answer came. `neverLeft` when the request provably never reached the site: no host, no connection, offline,
    /// a TLS failure, or its command cancelled before it was sent.
    case unreachable(neverLeft: Bool)
    /// No answer in the request's bound.
    case timedOut
    /// 404 or 410: the address is wrong or gone.
    case notFound
    /// Any other status from 400 to 499: the site refused the request itself (a throttle, a block, a request it won't
    /// take).
    case requestRefused(status: Int)
    /// A status of 500 or more, or the site's own answer that it is failing.
    case serverError
    /// The site asked for a sign-in: the recorder refused its stored sign-in, or the admin side served its session-expired
    /// page at its own address, before the command's sign-in.
    case signedOut
    /// The admin side ended its session after the command's own sign-in post: its session-expired page in answer to the
    /// post, or that page or its sign-in form where a page after it was expected.
    case sessionEndedAfterSignIn
    /// The site refused the account's credentials.
    case signInRefused
    /// The sign-in asked for a two-step code, which the app can't give.
    case twoStepAsked
    /// The recorder asks of a punch what the app can't give (a password, the camera, a location), or has no button for it.
    case unsupportedRecorder
    /// The timecard has no row for today.
    case noRowForToday
    /// An address not of the site configured: its origin is none of the recorder's, the admin side's or the login host's.
    case insecureURL
    /// An answer of a shape the driver doesn't know.
    case unexpectedAnswer

    var description: String {
        switch self {
        case .unreachable(neverLeft: true): return "no answer, and the request never left: no connection, or its command given up at its deadline"
        case .unreachable(neverLeft: false): return "no answer"
        case .timedOut: return "no answer in time"
        case .notFound: return "not found (404 or 410)"
        case .requestRefused(let status): return "the site refused the request (\(status))"
        case .serverError: return "the site is failing"
        case .signedOut: return "the site asked for a sign-in"
        case .sessionEndedAfterSignIn: return "the admin side ended its session after the sign-in"
        case .signInRefused: return "the credentials were refused"
        case .twoStepAsked: return "the sign-in asked for a two-step code"
        case .unsupportedRecorder: return "the recorder asks of a punch what the app can't give"
        case .noRowForToday: return "the timecard has no row for today"
        case .insecureURL: return "an address not of the site configured"
        case .unexpectedAnswer: return "an answer of a shape not known"
        }
    }
}
