import Foundation

/// One command carried to its outcome, and every decision on the way: whether the session lets it through, when to sign
/// in, what an answer means, and when a punch needs a sync to tell whether it landed. A value the queue holds; the queue
/// does what each step returns.
struct HelperTurn<Caller> {
    /// What the queue does next for this turn.
    enum Next {
        /// Ask the caller's store for credentials; the answer comes back to `credentialsLoaded`.
        case loadCredentials
        /// Sign in with these, on the command's behalf.
        case sendAuthenticate(HelperCredentials)
        /// Send the turn's command with these: after the store is read, or again after a sign-in.
        case sendCommand(HelperCredentials)
        /// The punch may have landed, so it is never sent again: its callers go with a sync put first, whose answer
        /// decides.
        case followUpSync
        /// The turn is over; `owesSync` when what the driver did is now unknown.
        case end(HelperOutcome, owesSync: Bool)
    }

    /// One caller's run(): its tag, and the completion that hears the turn's outcome with every tag that joined it.
    struct Ask {
        let caller: Caller
        let completion: (HelperOutcome, [Caller]) -> Void
    }

    /// The punch a follow-up sync judges, and who is waiting to hear about it.
    struct FollowedPunch {
        /// Clock-in or clock-out: only a punch is followed up.
        let command: HelperCommand
        let asks: [Ask]
        /// What its punch_unconfirmed answer read after the punch.
        let timecard: Timecard?
    }

    private enum Stage {
        case notStarted
        case loadingCredentials
        case signingIn(HelperCredentials)
        case sendingCommand(HelperCredentials)
    }

    let number: Int
    let command: HelperCommand
    var asks: [Ask]
    let followingUp: FollowedPunch?
    private var stage = Stage.notStarted
    private var stopped = false
    /// The session was signed out when the turn started, so a sign-in goes before the command.
    private var signsInFirst = false
    /// This turn has signed in: asked to sign in again after that, it ends.
    private var signedInThisTurn = false
    /// What a punch_unconfirmed answer read after the punch, for the sync that follows it up.
    private var readAfterPunch: Timecard?

    init(number: Int, command: HelperCommand, asks: [Ask]) {
        self.number = number
        self.command = command
        self.asks = asks
        followingUp = nil
    }

    /// The sync after a punch answered punch_unconfirmed: the punch's callers hear what it shows.
    init(number: Int, followingUp punch: HelperTurn) {
        self.number = number
        command = .sync
        asks = []
        followingUp = FollowedPunch(command: punch.command, asks: punch.asks, timecard: punch.readAfterPunch)
    }

    /// The session's gate, before the store is read or anything is sent.
    mutating func start(session: SiteSession) -> Next {
        // Nothing is asked of the site, so a sync owed stays owed.
        guard session != .refused else { return .end(.credentialsRefused, owesSync: false) }
        signsInFirst = session == .signedOut
        stage = .loadingCredentials
        return .loadCredentials
    }

    /// Every request of the turn carries them: each command signs in to the timecard, and a punch sends the browser id.
    /// A failed read is not none stored: the credentials may well be stored, and the store refused to give them.
    mutating func credentialsLoaded(_ read: CredentialsRead) -> Next {
        switch read {
        case .stored(let credentials):
            return signsInFirst ? signIn(with: credentials) : sendCommand(with: credentials)
        case .noneStored:
            return .end(.credentialsRequired, owesSync: false)
        case .failed(let message):
            return endedBeforeReadingTheTimecard(.credentialsUnreadable(message: message))
        }
    }

    /// The answer to the request in flight, and what it says of the session.
    mutating func answered(_ answer: DriverAnswer, session: inout SiteSession) -> Next {
        // A stopped turn's answer came from the driver the stop dropped, maybe of the credentials it came to replace:
        // it says nothing of the session the next command meets, which the stop reset.
        switch stage {
        case .signingIn(let credentials):
            if !stopped { session.signInAnswered(answer) }
            return signInAnswered(answer, with: credentials)
        case .sendingCommand(let credentials):
            if !stopped { session.commandAnswered(answer) }
            return commandAnswered(answer, with: credentials)
        case .notStarted, .loadingCredentials:
            preconditionFailure("the queue takes an answer only for the request in flight, which only a sign-in or a command is")
        }
    }

    /// stop() caught this turn. The request in flight is still answered, and nothing more is sent: the stop dropped
    /// that driver, and a new one after a change of account may be another account. While its credentials load, before
    /// any request, it ends now.
    mutating func stop() -> Next? {
        stopped = true
        guard case .loadingCredentials = stage else { return nil }
        return cancelled()
    }

    /// The deadline passed and the driver was discarded, its request maybe carried out.
    func discarded() -> Next {
        .end(.stateUnknown, owesSync: true)
    }

    /// The calls an ending makes on main: each caller hears the outcome, and the callers of the punch this sync follows
    /// up hear the punch's own; each with every caller of its own turn.
    func calls(for outcome: HelperOutcome) -> [() -> Void] {
        var calls = HelperTurn.calls(to: asks, hearing: outcome)
        if let punch = followingUp {
            calls += HelperTurn.calls(to: punch.asks, hearing: HelperTurn.outcome(of: punch, after: outcome))
        }
        return calls
    }

    /// A punch answered punch_unconfirmed, judged by the sync after it: landed when that sync's timecard shows it.
    static func outcome(of punch: FollowedPunch, after sync: HelperOutcome) -> HelperOutcome {
        if case .success(let timecard?) = sync, timecard.shows(punch.command) { return .success(timecard) }
        return .punchUnconfirmed(punch.timecard, followUpSync: sync)
    }

    private static func calls(to asks: [Ask], hearing outcome: HelperOutcome) -> [() -> Void] {
        let callers = asks.map { $0.caller }
        return asks.map { ask in { ask.completion(outcome, callers) } }
    }

    private mutating func signIn(with credentials: HelperCredentials) -> Next {
        stage = .signingIn(credentials)
        return .sendAuthenticate(credentials)
    }

    private mutating func sendCommand(with credentials: HelperCredentials) -> Next {
        stage = .sendingCommand(credentials)
        return .sendCommand(credentials)
    }

    /// Refused (invalid_credentials) is LoginFailed; any other code is what kept the command from running.
    private mutating func signInAnswered(_ answer: DriverAnswer, with credentials: HelperCredentials) -> Next {
        if stopped { return cancelled() }
        switch answer {
        case .ok:
            signedInThisTurn = true
            return sendCommand(with: credentials)
        case .failed(let code, let timecard):
            return .end(.failed(code, timecard), owesSync: false)
        }
    }

    private mutating func commandAnswered(_ answer: DriverAnswer, with credentials: HelperCredentials) -> Next {
        switch answer {
        case .ok(let timecard):
            return .end(.success(timecard), owesSync: false)
        case .failed(.invalidCredentials, _) where stopped:
            // The admin form refused the credentials the stop may have come to replace, as a stopped sign-in's refusal.
            return cancelled()
        case .failed(.authenticationRequired, let timecard):
            if stopped { return cancelled() }
            // Asked again after this turn's own sign-in: the site's fault, not a sign-in to retry, which would sign in
            // for ever. A turn's driver can't change before it ends, so one sign-in is all it can need.
            if signedInThisTurn { return .end(.failed(.authenticationRequired, timecard), owesSync: false) }
            return signIn(with: credentials)
        case .failed(.punchUnconfirmed, let timecard):
            if stopped { return .end(.punchUnconfirmed(timecard, followUpSync: .cancelled), owesSync: true) }
            readAfterPunch = timecard
            return .followUpSync
        case .failed(let code, let timecard):
            return .end(.failed(code, timecard), owesSync: false)
        }
    }

    /// Nothing was punched.
    private func cancelled() -> Next {
        endedBeforeReadingTheTimecard(.cancelled)
    }

    /// A follow-up sync that ends before it reads the timecard leaves its punch unknown, so a sync is owed.
    private func endedBeforeReadingTheTimecard(_ outcome: HelperOutcome) -> Next {
        .end(outcome, owesSync: followingUp != nil)
    }
}
