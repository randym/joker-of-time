import Foundation

/// The driver over HTTP: each request carried out step by step (the recorder's gateway takes the sign-in and the
/// punch, the admin side shows the timecard), with the one mapping from what ended a command to the code the queue
/// hears.
final class HTTPSiteDriver: SiteDriver {
    private let site: SiteAddresses
    private let bound: TimeInterval
    private let unrecognisedAnswerFile: URL
    private let gateway: RecorderGateway
    private let log: @Sendable (HelperLogLevel, String) -> Void

    /// - Parameters:
    ///   - bound: each request's longest run.
    ///   - unrecognisedAnswerFile: where an admin answer the driver couldn't read is kept, each replacing the last.
    ///   - log: the queue's, called from this driver's Task.
    init(
        site: SiteAddresses, bound: TimeInterval, unrecognisedAnswerFile: URL,
        log: @escaping @Sendable (HelperLogLevel, String) -> Void
    ) {
        self.site = site
        self.bound = bound
        self.unrecognisedAnswerFile = unrecognisedAnswerFile
        self.log = log
        gateway = RecorderGateway(site: site, bound: bound, log: log)
    }

    func answer(_ request: DriverRequest, with credentials: HelperCredentials) async -> DriverAnswer {
        let admin = AdminTimecard(site: site, bound: bound, unrecognisedAnswerFile: unrecognisedAnswerFile, log: log)
        var run = CommandRun(credentials: credentials, admin: admin)
        do {
            try await carryOut(request, &run)
            return .ok(run.read?.today)
        } catch {
            let code = Self.code(for: error, punchSent: run.punchSent)
            let reason = (error as? SiteFailure)?.description ?? (error as? PipelineEnd)?.description ?? "an error not known"
            log(.error, "\(request.name) ended \(code.rawValue) at \(run.step): \(reason)")
            return .failed(code, run.read?.today)
        }
    }

    /// The one mapping from what ended a command to its code (requirement 9's table). Once the punch was sent, anything
    /// is punch_unconfirmed: it may have landed.
    static func code(for error: Error, punchSent: Bool) -> HelperErrorCode {
        if punchSent { return .punchUnconfirmed }
        if let end = error as? PipelineEnd, case .refused(let code) = end { return code }
        guard let failure = error as? SiteFailure else { return .unknown }
        switch failure {
        case .unreachable: return .siteUnreachable
        case .timedOut: return .timeout
        case .notFound: return .notFound
        case .serverError: return .serverError
        // Not server_error, which the app's background syncs retry: a sign-in throttled or blocked would post the
        // password again at each retry.
        case .requestRefused: return .unknown
        case .signedOut: return .authenticationRequired
        // Not a sign-in asked: that would sign in again and send the command again, and the password would reach the
        // admin form a second time in it. Each command opens its admin session afresh, so the next one tries again.
        case .sessionEndedAfterSignIn: return .unknown
        case .signInRefused: return .invalidCredentials
        case .noRowForToday: return .unreadableTimecard
        case .twoStepAsked, .unsupportedRecorder, .insecureURL, .unexpectedAnswer: return .unknown
        }
    }

    /// The commit point (requirement 9): once its send began, a punch may have landed whatever failed, unless its
    /// request provably never left.
    static func punchMayHaveLeft(after error: Error) -> Bool {
        error as? SiteFailure != .unreachable(neverLeft: true)
    }

    /// Why a punch is refused before anything is sent, or nil when it may go. A clock-out closes today's shift or,
    /// when today has no clock-in, one open since yesterday, past midnight.
    static func refusal(of punch: RecorderGateway.Punch, after read: TimecardRead) -> HelperErrorCode? {
        switch punch {
        case .clockIn:
            return read.today.clockedInAt == nil ? nil : .alreadyClockedIn
        case .clockOut:
            if read.today.clockedOutAt != nil { return .alreadyClockedOut }
            let openSinceYesterday = read.yesterday?.clockedInAt != nil && read.yesterday?.clockedOutAt == nil
            return read.today.clockedInAt == nil && !openSinceYesterday ? .notClockedIn : nil
        }
    }

    /// Whether the punch shows where it didn't before it was sent: a clock-in on today's row; a clock-out on today's,
    /// or on yesterday's, where the recorder may land the end of a shift past midnight.
    static func shows(_ punch: RecorderGateway.Punch, before: TimecardRead, after: TimecardRead) -> Bool {
        func appeared(_ time: (Punches) -> String?, _ before: Punches?, _ after: Punches?) -> Bool {
            after.flatMap(time) != nil && before.flatMap(time) == nil
        }
        let (today, todayBefore) = (Punches(after.today), Punches(before.today))
        switch punch {
        case .clockIn:
            return appeared(\.clockedInAt, todayBefore, today)
        case .clockOut:
            return appeared(\.clockedOutAt, todayBefore, today) || appeared(\.clockedOutAt, before.yesterday, after.yesterday)
        }
    }

    /// The most HTTP requests each request sends, each within its bound, which the queue's deadlines are sized from:
    /// the sign-in 1, the gateway's; a sync 4, the check, the admin address, the sign-in form's post (its 307 followed
    /// in the same request) and the timecard its answer leads on to; a clock-in 7, a sync's 4, the punch, and the
    /// timecard after it, which may lead on once; a clock-out 11, a clock-in's and the previous period before and after
    /// the punch, each of which may lead on once. A step added to `carryOut` changes its count.
    static func mostRequests(for request: DriverRequest) -> Int {
        switch request {
        case .authenticate: return 1
        case .command(.sync): return 4
        case .command(.clockIn): return 7
        case .command(.clockOut): return 11
        }
    }

    private func carryOut(_ request: DriverRequest, _ run: inout CommandRun) async throws {
        switch request {
        case .authenticate:
            run.step = "the sign-in"
            try await gateway.signIn(with: run.credentials)
        case .command(.sync):
            try await read(&run, before: nil)
        case .command(.clockIn):
            try await punch(.clockIn, &run)
        case .command(.clockOut):
            try await punch(.clockOut, &run)
        }
    }

    /// The check, then the timecard; for a clock-out with no clock-in today and no row for yesterday on the page, the
    /// previous period too, for yesterday's.
    private func read(_ run: inout CommandRun, before punch: RecorderGateway.Punch?) async throws {
        run.step = "the check"
        try await gateway.check()
        run.step = "the timecard"
        let rows = try await run.admin.read(signingInWith: run.credentials)
        try readToday(in: rows, &run)
        guard punch == .clockOut, let read = run.read, read.today.clockedInAt == nil, read.yesterday == nil else { return }
        run.readsPreviousPeriod = true
        try await readPreviousPeriod(&run)
    }

    /// Today's row of the rows just read; a timecard without one is kept for the user to look at.
    private func readToday(in rows: [TimecardRow], _ run: inout CommandRun) throws {
        do {
            run.read = try TimecardRows.read(rows, on: run.days, at: Date())
        } catch {
            run.admin.keepLastAnswer()
            throw error
        }
    }

    private func readPreviousPeriod(_ run: inout CommandRun) async throws {
        run.step = "the previous period"
        let rows = try await run.admin.readPreviousPeriod()
        guard let read = run.read else { return }
        run.read = TimecardRead(today: read.today, yesterday: TimecardRows.yesterday(in: rows, on: run.days))
    }

    private func punch(_ punch: RecorderGateway.Punch, _ run: inout CommandRun) async throws {
        try await read(&run, before: punch)
        guard let before = run.read else { throw SiteFailure.unexpectedAnswer }
        if let refusal = Self.refusal(of: punch, after: before) { throw PipelineEnd.refused(refusal) }
        run.step = "the punch"
        let fields = try gateway.prepare(punch, browserID: run.credentials.browserID, at: Date())
        do {
            try await gateway.send(punch: fields)
        } catch {
            if Self.punchMayHaveLeft(after: error) { run.markPunchSent() }
            throw error
        }
        run.markPunchSent()
        run.step = "the timecard after the punch"
        let rows = try await run.admin.readAgain()
        try readToday(in: rows, &run)
        if run.readsPreviousPeriod { try await readPreviousPeriod(&run) }
        run.step = "the punch's confirmation"
        guard let after = run.read, Self.shows(punch, before: before, after: after) else { throw PipelineEnd.punchNotShown }
    }
}

/// What the pipeline itself ends a command with.
enum PipelineEnd: Error, CustomStringConvertible {
    /// The timecard refuses the punch before anything is sent.
    case refused(HelperErrorCode)
    /// The timecard read after the punch doesn't show it.
    case punchNotShown

    var description: String {
        switch self {
        case .refused(let code): return "refused, \(code.rawValue)"
        case .punchNotShown: return "the timecard doesn't show the punch"
        }
    }
}

/// One command's run: the days it reads, taken once as it starts, what it read last, and whether its punch was sent.
private struct CommandRun {
    let credentials: HelperCredentials
    let days = CommandDays(now: Date())
    /// The admin side, on a connection of the command's own, ended with it.
    let admin: AdminTimecard
    /// The step under way, for the log.
    var step = "the start"
    /// The latest read. Once the punch is sent, only a read after it.
    var read: TimecardRead?
    /// Yesterday was read from the previous period, so it is read there again after the punch.
    var readsPreviousPeriod = false
    private(set) var punchSent = false

    init(credentials: HelperCredentials, admin: AdminTimecard) {
        self.credentials = credentials
        self.admin = admin
    }

    mutating func markPunchSent() {
        punchSent = true
        read = nil
    }
}

private extension Punches {
    init(_ timecard: Timecard) {
        self.init(clockedInAt: timecard.clockedInAt, clockedOutAt: timecard.clockedOutAt)
    }
}
