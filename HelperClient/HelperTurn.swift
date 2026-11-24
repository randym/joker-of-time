import Foundation

/// One command carried to its outcome, and every decision on the way: what an answer means, when to sign in again,
/// and when a punch needs a sync to tell whether it landed. A value the queue holds; the queue does what each step
/// returns.
struct HelperTurn {
    /// What the queue does next for this turn.
    enum Next {
        /// Send the turn's command: the first time, or again after a re-login.
        case sendCommand
        /// Ask the caller's store for credentials; the answer comes back to `credentialsLoaded`.
        case loadCredentials
        /// Sign in with these, on the command's behalf.
        case sendAuthenticate(HelperCredentials)
        /// The punch may have landed, so it is never sent again: its callers go with a sync put first, whose answer
        /// decides.
        case followUpSync
        /// The turn is over; `owesSync` when what the helper did is now unknown.
        case end(HelperOutcome, owesSync: Bool)
    }

    /// The punch a follow-up sync judges, and who is waiting to hear about it.
    struct FollowedPunch {
        let command: HelperCommand
        let completions: [(HelperOutcome) -> Void]
        /// What its punch_unconfirmed answer read after the click.
        let timecard: Timecard?
    }

    private enum Stage {
        case waiting
        case command
        case credentials
        case authenticate
    }

    /// Its own re-login, and one more on the fresh helper its command went to when the signed-in one was gone.
    private static let maximumSignIns = 2

    let number: Int
    let command: HelperCommand
    var completions: [(HelperOutcome) -> Void]
    let followingUp: FollowedPunch?
    /// A sync owed after a hang has been put ahead of this command, which runs next whatever that sync's outcome.
    var precededBySync = false
    private var stage = Stage.waiting
    private var stopped = false
    /// What a punch_unconfirmed answer read after the click, for the sync that follows it up.
    private var readAfterClick: Timecard?
    /// The helper this turn's latest sign-in landed on, by its number. A fresh helper starts signed out
    /// (src/browser.ts), so one that took the command in that helper's place never saw the sign-in.
    private var signedInOn: Int?
    private var signIns = 0

    init(number: Int, command: HelperCommand, completions: [(HelperOutcome) -> Void]) {
        self.number = number
        self.command = command
        self.completions = completions
        followingUp = nil
    }

    /// The sync after a punch answered punch_unconfirmed: the punch's callers hear what it shows.
    init(number: Int, followingUp punch: HelperTurn) {
        self.number = number
        command = .sync
        completions = []
        followingUp = FollowedPunch(command: punch.command, completions: punch.completions, timecard: punch.readAfterClick)
    }

    mutating func start() -> Next {
        stage = .command
        return .sendCommand
    }

    /// The answer, and the number of the helper that gave it.
    mutating func answered(_ answer: HelperAnswer, by helper: Int) -> Next {
        if stage == .authenticate { return signInAnswered(answer, by: helper) }
        return commandAnswered(answer, by: helper)
    }

    mutating func credentialsLoaded(_ credentials: HelperCredentials?) -> Next {
        guard let credentials = credentials else { return .end(.credentialsRequired, owesSync: false) }
        stage = .authenticate
        return .sendAuthenticate(credentials)
    }

    /// stop() caught this turn. The request in flight is still answered, and nothing more is sent: the stop closed that
    /// helper's input, and a fresh helper after a change of account may be another account. While credentials load,
    /// between two requests, it ends now.
    mutating func stop() -> Next? {
        stopped = true
        return stage == .credentials ? cancelled() : nil
    }

    func helperEnded() -> Next {
        .end(.stateUnknown, owesSync: true)
    }

    func helperCouldNotStart() -> Next {
        .end(.nodeNotFound, owesSync: false)
    }

    /// The calls an ending makes on main: each caller hears the outcome, and the callers of the punch this sync follows
    /// up hear the punch's own.
    func calls(for outcome: HelperOutcome) -> [() -> Void] {
        var calls: [() -> Void] = []
        for completion in completions {
            calls.append { completion(outcome) }
        }
        if let punch = followingUp {
            let punchOutcome = HelperTurn.outcome(of: punch, after: outcome)
            for completion in punch.completions {
                calls.append { completion(punchOutcome) }
            }
        }
        return calls
    }

    /// A punch answered punch_unconfirmed, judged by the sync after it: landed when that sync's timecard shows it.
    static func outcome(of punch: FollowedPunch, after sync: HelperOutcome) -> HelperOutcome {
        if case .success(let timecard?) = sync, timecard.shows(punch.command) { return .success(timecard) }
        return .punchUnconfirmed(punch.timecard, followUpSync: sync)
    }

    private mutating func commandAnswered(_ answer: HelperAnswer, by helper: Int) -> Next {
        switch answer {
        case .ok(let timecard):
            return .end(.success(timecard), owesSync: false)
        case .failed(.authenticationRequired, let timecard):
            if stopped { return cancelled() }
            // Asked again by the helper it just signed in on: the helper's own fault, not a sign-in to retry. Any
            // other helper gets a sign-in of its own while the turn has one left: a helper that dies after each
            // sign-in would otherwise start a helper and a browser per sign-in, and hold every command behind this one.
            if helper == signedInOn || signIns == HelperTurn.maximumSignIns {
                return .end(.failed(.authenticationRequired, timecard), owesSync: false)
            }
            stage = .credentials
            return .loadCredentials
        case .failed(.punchUnconfirmed, let timecard):
            if stopped { return .end(.punchUnconfirmed(timecard, followUpSync: .cancelled), owesSync: true) }
            readAfterClick = timecard
            return .followUpSync
        case .failed(let code, let timecard):
            return .end(.failed(code, timecard), owesSync: false)
        }
    }

    /// Refused (invalid_credentials) is LoginFailed; any other code is what kept the command from running.
    private mutating func signInAnswered(_ answer: HelperAnswer, by helper: Int) -> Next {
        if stopped { return cancelled() }
        switch answer {
        case .ok:
            stage = .command
            signedInOn = helper
            signIns += 1
            return .sendCommand
        case .failed(let code, let timecard):
            return .end(.failed(code, timecard), owesSync: false)
        }
    }

    /// Nothing was clicked. A follow-up sync that ends before reading the timecard leaves its punch unknown, so a sync
    /// is owed.
    private func cancelled() -> Next {
        .end(.cancelled, owesSync: followingUp != nil)
    }
}
