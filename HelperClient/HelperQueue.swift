import Foundation

public enum HelperLogLevel {
    case error
    case info
    case verbose
}

/// The app's one way to the site: it sends commands one at a time, in arrival order, each carried to its outcome over a
/// driver it makes and drops. Every entry point is safe from any thread and returns at once; every completion and event
/// arrives on main.
///
/// All its state lives on one serial queue, and nothing on that queue waits: an answer, a deadline and the caller's
/// credentials each arrive as an event naming the request or turn it is about, and one no longer current is dropped.
/// The decisions are each turn's (HelperTurn) and the session's (SiteSession), but for the queue's own: which waiting
/// sync a sync joins, where a sync owed goes, and what pays it. That queue, not the compiler, is what makes it safe to
/// share, hence unchecked.
public final class HelperQueue<Caller>: @unchecked Sendable {
    private typealias Turn = HelperTurn<Caller>

    private struct InFlight {
        let id: String
        let sent: DriverRequest
        let task: Task<Void, Never>
        let deadline: DispatchWorkItem
    }

    private let stateQueue = DispatchQueue(label: "HelperClient.HelperQueue")
    private let makeDriver: () -> SiteDriver
    private let credentials: () -> CredentialsRead
    private let timings: HelperTimings
    private let log: @Sendable (HelperLogLevel, String) -> Void
    private let onEvent: (HelperEvent) -> Void

    private var waiting: [Turn] = []
    private var turn: Turn?
    private var inFlight: InFlight?
    /// The driver that takes the next request: nil until one is needed, and again once it is dropped.
    private var driver: SiteDriver?
    /// Whether the site has us signed in, or refused the credentials; every turn passes it first.
    private var session = SiteSession.signedOut
    /// Set when what the driver did is unknown; a sync goes before the next command until one is answered.
    private var syncOwed = false
    /// The turn a sync owed was last put before: it runs next whatever that sync's outcome, and isn't put after
    /// another.
    private var turnAfterOwedSync: Int?
    private var requestCount = 0
    private var turnCount = 0

    /// - Parameters:
    ///   - makeDriver: a new driver, signed out, made when a request needs one and none is current.
    ///   - credentials: called off main and off the queue at each turn's start, once the session lets it through. It may
    ///     block (the keychain), and must touch nothing main owns.
    ///   - log: called on the queue's own thread and the driver's, never with a secret.
    ///   - onEvent: called on main.
    init(
        makeDriver: @escaping () -> SiteDriver,
        credentials: @escaping () -> CredentialsRead,
        timings: HelperTimings,
        log: @escaping @Sendable (HelperLogLevel, String) -> Void,
        onEvent: @escaping (HelperEvent) -> Void
    ) {
        self.makeDriver = makeDriver
        self.credentials = credentials
        self.timings = timings
        self.log = log
        self.onEvent = onEvent
    }

    /// Queues the command for the caller. Its completion is called once, on main, with the outcome and every caller its
    /// turn answered, in the order they asked: a sync asked while a sync waits joins it, and both hear one outcome.
    public func run(
        _ command: HelperCommand, for caller: Caller, completion: @escaping (HelperOutcome, _ callers: [Caller]) -> Void
    ) {
        let ask = Turn.Ask(caller: caller, completion: completion)
        stateQueue.async { self.enqueue(command, ask) }
    }

    /// Answers every waiting command cancelled and drops the driver: the command in flight runs on to its answer on the
    /// dropped driver, its own steps not cut short (a punch's included), and nothing is sent for it after that; the next
    /// command goes to a new driver, which signs in. It lifts a refusal of the credentials: after they are saved or
    /// cleared, and before a quit.
    public func stop() {
        stateQueue.async { self.stopOnQueue() }
    }

    private func enqueue(_ command: HelperCommand, _ ask: Turn.Ask) {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        // Only the last waiting turn is joined: behind any other command, a joining caller would hear a timecard read
        // before a command it queued behind.
        if command == .sync, waiting.last?.command == .sync {
            waiting[waiting.count - 1].asks.append(ask)
        } else {
            turnCount += 1
            waiting.append(Turn(number: turnCount, command: command, asks: [ask]))
        }
        deliver(startNextTurn())
    }

    private func stopOnQueue() {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        var calls: [() -> Void] = []
        for cancelled in waiting {
            calls += cancelled.calls(for: .cancelled)
        }
        waiting = []
        // The request in flight keeps its driver until it answers. The next command may be another account's.
        if driver != nil { log(.info, "stopped: the next command goes to a new driver") }
        driver = nil
        session.reset()
        calls += advanceTurn { $0.stop() }
        deliver(calls)
    }

    /// Starts the turn at the head of the queue when none is being carried, a sync owed going first.
    private func startNextTurn() -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        guard turn == nil else { return [] }
        guard !waiting.isEmpty else { return [reported(.running(nil))] }
        if syncOwed, waiting[0].command != .sync, turnAfterOwedSync != waiting[0].number {
            turnAfterOwedSync = waiting[0].number
            turnCount += 1
            waiting.insert(Turn(number: turnCount, command: .sync, asks: []), at: 0)
        }
        var next = waiting.removeFirst()
        let step = next.start(session: session)
        turn = next
        return [reported(.running(next.command))] + act(on: step, for: next)
    }

    /// The current turn's step, and what it decided done: the turn is a value, so the step's changes are written back
    /// before anything acts on them.
    private func advanceTurn(_ step: (inout Turn) -> Turn.Next?) -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        guard var current = turn else { return [] }
        let next = step(&current)
        turn = current
        guard let next = next else { return [] }
        return act(on: next, for: current)
    }

    /// Does what the turn decided: a request sent, the credentials asked for, or the next turn started, now; the calls
    /// it makes on main returned, for one hop.
    private func act(on next: Turn.Next, for current: Turn) -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        switch next {
        case .loadCredentials:
            loadCredentials(forTurn: current.number)
            return []
        case .sendAuthenticate(let credentials):
            send(.authenticate, credentials: credentials)
            return []
        case .sendCommand(let credentials):
            send(.command(current.command), credentials: credentials)
            return []
        case .followUpSync:
            turn = nil
            turnCount += 1
            waiting.insert(Turn(number: turnCount, followingUp: current), at: 0)
            return startNextTurn()
        case .end(let outcome, let owesSync):
            turn = nil
            if owesSync { syncOwed = true }
            return current.calls(for: outcome) + startNextTurn()
        }
    }

    /// Sends the request to the current driver, making one when there is none, and arms its deadline.
    private func send(_ request: DriverRequest, credentials: HelperCredentials) {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        requestCount += 1
        let id = "\(request.name)-\(requestCount)"
        log(.info, "sending \(id)")
        let target = currentDriver()
        // The driver sends only inside this Task, so cancelling it stops the request in flight and anything after it.
        let task = Task { [weak self] in
            let answer = await target.answer(request, with: credentials)
            guard let self = self else { return }
            self.stateQueue.async { self.answered(answer, to: id) }
        }
        let deadline = DispatchWorkItem { [weak self] in self?.deadlinePassed(id) }
        inFlight = InFlight(id: id, sent: request, task: task, deadline: deadline)
        stateQueue.asyncAfter(deadline: .now() + timings.deadline(for: request), execute: deadline)
    }

    private func currentDriver() -> SiteDriver {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        if let driver = driver { return driver }
        log(.info, "a new driver, signed out")
        let made = makeDriver()
        driver = made
        return made
    }

    private func answered(_ answer: DriverAnswer, to id: String) {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        // A driver discarded at its deadline still answers, its cancelled request ending: taken, that answer would be
        // read as the answer to the request now in flight.
        guard let request = inFlight, request.id == id else {
            log(.info, "\(id) was answered after it was given up, so the answer is dropped")
            return
        }
        request.deadline.cancel()
        inFlight = nil
        log(.info, "\(id): \(describe(answer))")
        // Any answer to a sync pays a sync owed, a failed one too: still owed, it would go before every command while
        // the site stays down. No punch relies on it: the driver reads the timecard before any punch, and refuses one
        // already there.
        if request.sent == .command(.sync) { syncOwed = false }
        deliver(advanceTurn { $0.answered(answer, session: &session) })
    }

    /// No answer in time: the driver is discarded with its session, and its request, maybe carried out, is cancelled.
    /// Nothing more is sent on it, so the turn settles now, and the sync owed goes to a new driver.
    private func deadlinePassed(_ id: String) {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        guard let request = inFlight, request.id == id else { return }
        log(.error, "no answer to \(id) in \(timings.deadline(for: request.sent)) s, so its driver is discarded")
        request.task.cancel()
        inFlight = nil
        driver = nil
        session.reset()
        guard let current = turn else { return }
        deliver(act(on: current.discarded(), for: current))
    }

    private func loadCredentials(forTurn number: Int) {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        let provider = credentials
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = provider()
            guard let self = self else { return }
            self.stateQueue.async { self.credentialsLoaded(loaded, forTurn: number) }
        }
    }

    private func credentialsLoaded(_ loaded: CredentialsRead, forTurn number: Int) {
        dispatchPrecondition(condition: .onQueue(stateQueue))
        guard turn?.number == number else { return }
        deliver(advanceTurn { $0.credentialsLoaded(loaded) })
    }

    /// One hop to main for everything an event produced, in order.
    private func deliver(_ calls: [() -> Void]) {
        guard !calls.isEmpty else { return }
        DispatchQueue.main.async {
            for call in calls {
                call()
            }
        }
    }

    private func reported(_ event: HelperEvent) -> () -> Void {
        let onEvent = self.onEvent
        return { onEvent(event) }
    }

    private func describe(_ answer: DriverAnswer) -> String {
        switch answer {
        case .ok: return "ok"
        case .failed(let code, _): return code.rawValue
        }
    }
}

extension HelperQueue {
    /// A queue that carries commands to the site over HTTP.
    /// - Parameters:
    ///   - site: where the site is, as the build configured it.
    ///   - unrecognisedAnswerFile: where an admin answer the driver couldn't read is kept, for the user to look at,
    ///     each replacing the last.
    ///   - credentials: called off main and off the queue at each turn's start, once the session lets it through. It may
    ///     block (the keychain), and must touch nothing main owns.
    ///   - log: called on the queue's own thread and the driver's, never with a secret.
    ///   - onEvent: called on main.
    public convenience init(
        site: SiteAddresses,
        unrecognisedAnswerFile: URL,
        credentials: @escaping () -> CredentialsRead,
        log: @escaping @Sendable (HelperLogLevel, String) -> Void,
        onEvent: @escaping (HelperEvent) -> Void
    ) {
        self.init(
            site: site, unrecognisedAnswerFile: unrecognisedAnswerFile, timings: .http, credentials: credentials,
            log: log, onEvent: onEvent
        )
    }

    convenience init(
        site: SiteAddresses,
        unrecognisedAnswerFile: URL,
        timings: HelperTimings,
        credentials: @escaping () -> CredentialsRead,
        log: @escaping @Sendable (HelperLogLevel, String) -> Void,
        onEvent: @escaping (HelperEvent) -> Void
    ) {
        self.init(
            makeDriver: {
                HTTPSiteDriver(
                    site: site, bound: timings.httpRequest, unrecognisedAnswerFile: unrecognisedAnswerFile, log: log
                )
            },
            credentials: credentials,
            timings: timings,
            log: log,
            onEvent: onEvent
        )
    }
}
