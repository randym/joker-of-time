import Foundation

// What the queue and the site's driver say to each other: the commands, the credentials, a request's answer and its
// error codes, which keep the meanings src/contract.ts gave them.

/// A command the app asks for. The queue sends `authenticate` itself, to sign in.
public enum HelperCommand: String, Equatable {
    case sync
    case clockIn = "clock-in"
    case clockOut = "clock-out"
}

/// The account the queue signs in with, and the browser id a punch sends, from the caller's store. Given to the driver
/// with each request of a turn, and kept by neither.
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
    /// Whether this timecard shows the punch: a clock-in time for clock-in, a clock-out time for clock-out.
    func shows(_ punch: HelperCommand) -> Bool {
        switch punch {
        case .clockIn: return clockedInAt != nil
        case .clockOut: return clockedOutAt != nil
        case .sync: return false
        }
    }
}

/// The thirteen error codes (src/contract.ts, ErrorCode).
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

/// What a request asks the driver: a caller's command, or the sign-in the queue sends on its behalf.
enum HelperRequestName: String {
    case authenticate
    case sync
    case clockIn = "clock-in"
    case clockOut = "clock-out"

    init(_ command: HelperCommand) {
        switch command {
        case .sync: self = .sync
        case .clockIn: self = .clockIn
        case .clockOut: self = .clockOut
        }
    }
}

/// What the driver answered a request.
enum HelperAnswer: Equatable, Sendable {
    case ok(Timecard?)
    case failed(HelperErrorCode, Timecard?)
}

/// The deadline for each request: past it, the driver is discarded.
public struct HelperTimings {
    public var authenticate: TimeInterval
    public var sync: TimeInterval
    public var clock: TimeInterval

    public init(authenticate: TimeInterval, sync: TimeInterval, clock: TimeInterval) {
        self.authenticate = authenticate
        self.sync = sync
        self.clock = clock
    }

    /// Each command's longest run in the helper's contract plus 60 s (src/contract.ts, its Time paragraph:
    /// authenticate 2 min 45 s, sync 3 min 30 s, clock-in and clock-out 7 min 15 s).
    public static let contract = HelperTimings(authenticate: 165 + 60, sync: 210 + 60, clock: 435 + 60)

    func deadline(for name: HelperRequestName) -> TimeInterval {
        switch name {
        case .authenticate: return authenticate
        case .sync: return sync
        case .clockIn, .clockOut: return clock
        }
    }
}
