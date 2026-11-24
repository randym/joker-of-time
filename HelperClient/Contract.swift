import Foundation

// The helper's contract (src/contract.ts on refactor/v2) as the Swift side writes and reads it: one request line on
// the helper's stdin per command, one response line on its stdout per request.

/// A command the app asks the helper for. The queue sends `authenticate` itself, only to sign in again.
public enum HelperCommand: String, Equatable {
    case sync
    case clockIn = "clock-in"
    case clockOut = "clock-out"
}

/// The account the queue signs in with, from the caller's store. It crosses only in an authenticate request line.
public struct HelperCredentials {
    public let login: String
    public let password: String

    public init(login: String, password: String) {
        self.login = login
        self.password = password
    }
}

/// Today's row of the timecard, as the helper read it.
public struct Timecard: Decodable, Equatable {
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

/// The helper's thirteen error codes (src/contract.ts, ErrorCode).
public enum HelperErrorCode: String, CaseIterable, Equatable {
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

/// What a request asks the helper: a caller's command, or the sign-in the queue sends on its behalf.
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

    /// The contract's table of answers: whether the helper gives this request that answer. Any request can succeed;
    /// each error code comes only from the steps that fail that way (src/commands.ts at 3a9070f: each command's steps,
    /// and the code each failure becomes). Any other answer is a protocol fault.
    func allows(_ answer: HelperAnswer) -> Bool {
        guard case .failed(let code, _) = answer else { return true }
        return Self.answered(with: code).contains(self)
    }

    /// The requests the helper answers with this code.
    private static func answered(with code: HelperErrorCode) -> Set<HelperRequestName> {
        switch code {
        // A page load, the recorder's gateway or the browser, which every request uses.
        case .notFound, .serverError, .siteUnreachable, .timeout, .unknown:
            return [.authenticate, .sync, .clockIn, .clockOut]
        // The gateway refusing the account, which only a sign-in asks it.
        case .invalidCredentials:
            return [.authenticate]
        // Only an authenticate line can be one the helper can't take: an empty login or password (src/contract.ts,
        // readRequest).
        case .invalidRequest:
            return [.authenticate]
        // The signed-in recorder and the timecard, which a sign-in never opens.
        case .authenticationRequired, .unreadableTimecard:
            return [.sync, .clockIn, .clockOut]
        // Refused before the click, each by its own command's check of the timecard.
        case .alreadyClockedIn:
            return [.clockIn]
        case .notClockedIn, .alreadyClockedOut:
            return [.clockOut]
        // Only after a click.
        case .punchUnconfirmed:
            return [.clockIn, .clockOut]
        }
    }
}

/// One request line. Only authenticate's carries credentials, and no request line is ever logged.
struct HelperRequest: Encodable {
    let id: String
    let name: String
    let login: String?
    let password: String?

    init(id: String, name: HelperRequestName, credentials: HelperCredentials? = nil) {
        self.id = id
        self.name = name.rawValue
        login = credentials?.login
        password = credentials?.password
    }

    /// The JSON, and the newline that ends it.
    func line() -> Data {
        // A value made only of strings always encodes.
        var line = try! JSONEncoder().encode(self)
        line.append(UInt8(ascii: "\n"))
        return line
    }
}

/// What the helper answered a request.
enum HelperAnswer: Equatable {
    case ok(Timecard?)
    case failed(HelperErrorCode, Timecard?)

    var timecard: Timecard? {
        switch self {
        case .ok(let timecard), .failed(_, let timecard):
            return timecard
        }
    }
}

/// One response line: the id of the request it answers, and the answer.
struct HelperResponse: Equatable {
    let id: String
    let answer: HelperAnswer

    /// Nil for a line the contract doesn't allow: not JSON, a field missing or of the wrong type, or an error code
    /// outside the thirteen. The queue treats that as a protocol fault.
    static func decode(_ line: Data) -> HelperResponse? {
        guard let fields = try? JSONDecoder().decode(Fields.self, from: line) else { return nil }
        if fields.ok { return HelperResponse(id: fields.id, answer: .ok(fields.timecard)) }
        guard let error = fields.error, let code = HelperErrorCode(rawValue: error) else { return nil }
        return HelperResponse(id: fields.id, answer: .failed(code, fields.timecard))
    }

    private struct Fields: Decodable {
        let id: String
        let ok: Bool
        let error: String?
        let timecard: Timecard?
    }
}

/// The hang guard's deadline for each request, and the waits around a helper's end.
public struct HelperTimings {
    public var authenticate: TimeInterval
    public var sync: TimeInterval
    public var clock: TimeInterval
    /// How long a helper being ended gets to exit before it is killed, and how long one that exited by itself gets for
    /// its output to end.
    public var browserClose: TimeInterval
    /// How long a stopped helper with nothing left to answer gets to exit by itself before it is ended.
    public var shutdown: TimeInterval

    public init(
        authenticate: TimeInterval, sync: TimeInterval, clock: TimeInterval, browserClose: TimeInterval,
        shutdown: TimeInterval
    ) {
        self.authenticate = authenticate
        self.sync = sync
        self.clock = clock
        self.browserClose = browserClose
        self.shutdown = shutdown
    }

    /// Each command's longest run in the helper's contract plus 60 s (src/contract.ts, its Time paragraph:
    /// authenticate 2 min 45 s, sync 3 min 30 s, clock-in and clock-out 7 min 15 s); its browserClose bound, 10 s; and
    /// its shutdown, which waits at most browserClose for the browser to close and then exits (src/browser.ts
    /// closeBrowser, src/daemon.ts shutDown), plus 5 s.
    public static let contract = HelperTimings(
        authenticate: 165 + 60, sync: 210 + 60, clock: 435 + 60, browserClose: 10, shutdown: 10 + 5
    )

    func deadline(for name: HelperRequestName) -> TimeInterval {
        switch name {
        case .authenticate: return authenticate
        case .sync: return sync
        case .clockIn, .clockOut: return clock
        }
    }
}
