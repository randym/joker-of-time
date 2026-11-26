import Foundation

// The contract between the queue, its caller's store and the site's driver: the commands, the credentials and what a
// read of the store found, a request's answer and its error codes.

/// A command the app asks for. The queue sends `authenticate` itself, to sign in.
public enum HelperCommand: String, Equatable {
    case sync
    case clockIn = "clock-in"
    case clockOut = "clock-out"
}

/// The account the queue signs in with, and the browser id a punch sends, from the caller's store. Held by the turn
/// until it ends, and given to the driver with each of its requests; the driver keeps none of them.
public struct HelperCredentials {
    public let login: String
    public let password: String
    /// The id the recorder knows this Mac by: made once by the app and stored beside the account.
    public let browserID: String

    public init(login: String, password: String, browserID: String) {
        self.login = login
        self.password = password
        self.browserID = browserID
    }
}

/// The credentials ride in the turn's steps and the driver's requests, through code that logs: printed, interpolated,
/// reflected or dumped, they show none of their values.
extension HelperCredentials: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "HelperCredentials(not shown)"
    }

    public var debugDescription: String {
        description
    }

    public var customMirror: Mirror {
        Mirror(self, children: [], displayStyle: .struct)
    }
}

/// What a read of the caller's store found.
public enum CredentialsRead {
    case stored(HelperCredentials)
    case noneStored
    /// The message is the one Settings shows.
    case failed(message: String)
}

/// Today's row of the timecard, as the driver read it.
public struct Timecard: Equatable, Sendable {
    /// The day the command started, YYYY-MM-DD.
    public let date: String
    /// Today's 勤務日種別 is 平日 or blank.
    public let isWorkingDay: Bool
    /// HH:mm, or nil.
    public let clockedInAt: String?
    /// HH:mm, or nil.
    public let clockedOutAt: String?
    /// When it was read, ISO 8601.
    public let syncedAt: String
}

extension Timecard {
    /// Whether this timecard shows the punch: a clock-in time for clock-in, a clock-out time for clock-out. Only a punch
    /// is followed up, so a sync is shown by none.
    func shows(_ punch: HelperCommand) -> Bool {
        switch punch {
        case .clockIn: return clockedInAt != nil
        case .clockOut: return clockedOutAt != nil
        case .sync: return false
        }
    }
}

/// The thirteen error codes a failed request ends with.
public enum HelperErrorCode: String, CaseIterable, Equatable, Sendable {
    case authenticationRequired = "authentication_required"
    case invalidCredentials = "invalid_credentials"
    case alreadyClockedIn = "already_clocked_in"
    case notClockedIn = "not_clocked_in"
    case alreadyClockedOut = "already_clocked_out"
    case punchUnconfirmed = "punch_unconfirmed"
    case unreadableTimecard = "unreadable_timecard"
    case notFound = "not_found"
    case serverError = "server_error"
    case siteUnreachable = "site_unreachable"
    case timeout
    case invalidRequest = "invalid_request"
    case unknown
}

/// What the queue asks a driver: the sign-in it sends on a command's behalf, or the command itself.
enum DriverRequest: Equatable {
    case authenticate
    case command(HelperCommand)

    /// Its name in the log and in the queue's request ids.
    var name: String {
        switch self {
        case .authenticate: return "authenticate"
        case .command(let command): return command.rawValue
        }
    }
}

/// What the driver answered a request.
enum DriverAnswer: Equatable, Sendable {
    case ok(Timecard?)
    case failed(HelperErrorCode, Timecard?)
}

/// Each HTTP request's bound, and the deadline of each request the queue sends: past it, the driver is discarded.
struct HelperTimings {
    /// Each HTTP request's longest run, its redirects included.
    var httpRequest: TimeInterval
    var authenticate: TimeInterval
    var sync: TimeInterval
    var clock: TimeInterval

    func deadline(for request: DriverRequest) -> TimeInterval {
        switch request {
        case .authenticate: return authenticate
        case .command(.sync): return sync
        case .command(.clockIn), .command(.clockOut): return clock
        }
    }
}

extension HelperTimings {
    /// The deadlines from an HTTP request's bound: each request's most HTTP requests (HTTPSiteDriver.mostRequests) at
    /// the bound, plus 60 s, a backstop a driver that keeps its bounds never reaches. A punch's is the larger of a
    /// clock-in's and a clock-out's.
    init(httpRequestBound bound: TimeInterval) {
        func deadline(_ request: DriverRequest) -> TimeInterval {
            bound * Double(HTTPSiteDriver.mostRequests(for: request)) + 60
        }
        self.init(
            httpRequest: bound,
            authenticate: deadline(.authenticate),
            sync: deadline(.command(.sync)),
            clock: max(deadline(.command(.clockIn)), deadline(.command(.clockOut)))
        )
    }

    /// Stage 1's page and gateway bound, 30 s.
    static let http = HelperTimings(httpRequestBound: 30)
}
