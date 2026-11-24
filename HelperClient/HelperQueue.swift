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
/// The decisions are each turn's (HelperTurn) and the session's (SiteSession); this class does what they say. That
/// queue, not the compiler, is what makes it safe to share, hence unchecked.
public final class HelperQueue<Caller>: @unchecked Sendable {
    private typealias Turn = HelperTurn<Caller>

    private struct InFlight {
        let id: String
        let name: HelperRequestName
        let task: Task<Void, Never>
        let deadline: DispatchWorkItem
    }

    private let queue = DispatchQueue(label: "HelperClient.HelperQueue")
    private let makeDriver: () -> SiteDriver
    private let credentials: () -> HelperCredentials?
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
        credentials: @escaping () -> HelperCredentials?,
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
        queue.async { self.enqueue(command, ask) }
    }

    /// Answers every waiting command cancelled and drops the driver: the command in flight is still answered and sends
    /// nothing more, and the next command goes to a new driver, which signs in. It lifts a refusal of the credentials:
    /// after they are saved or cleared, and before a quit.
    public func stop() {
        queue.async { self.stopOnQueue() }
    }

    private func enqueue(_ command: HelperCommand, _ ask: Turn.Ask) {
        dispatchPrecondition(condition: .onQueue(queue))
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
        dispatchPrecondition(condition: .onQueue(queue))
        var calls: [() -> Void] = []
        for cancelled in waiting {
            calls += cancelled.calls(for: .cancelled)
        }
        waiting = []
        // The request in flight keeps its driver until it answers. The next command may be another account's.
        if driver != nil { log(.info, "stopped: the next command goes to a new driver") }
        driver = nil
        session.reset()
        if var current = turn {
            let next = current.stop()
            turn = current
            if let next = next { calls += act(on: next, for: current) }
        }
        deliver(calls)
    }

    /// Starts the turn at the head of the queue when none is being carried, a sync owed going first.
    private func startNextTurn() -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(queue))
        guard turn == nil else { return [] }
        guard !waiting.isEmpty else { return [reported(.running(nil))] }
        if syncOwed, waiting[0].command != .sync, !waiting[0].precededBySync {
            waiting[0].precededBySync = true
            turnCount += 1
            waiting.insert(Turn(number: turnCount, command: .sync, asks: []), at: 0)
        }
        var next = waiting.removeFirst()
        let step = next.start(session: session)
        turn = next
        return [reported(.running(next.command))] + act(on: step, for: next)
    }

    /// Does what the turn decided.
    private func act(on next: Turn.Next, for current: Turn) -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(queue))
        switch next {
        case .loadCredentials:
            loadCredentials(forTurn: current.number)
            return []
        case .sendAuthenticate(let credentials):
            send(.authenticate, credentials: credentials)
            return []
        case .sendCommand(let credentials):
            send(HelperRequestName(current.command), credentials: credentials)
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
    private func send(_ name: HelperRequestName, credentials: HelperCredentials) {
        dispatchPrecondition(condition: .onQueue(queue))
        requestCount += 1
        let id = "\(name.rawValue)-\(requestCount)"
        log(.info, "sending \(id)")
        let target = currentDriver()
        // The driver sends only inside this Task, so cancelling it stops the request in flight and anything after it.
        let task = Task { [weak self] in
            let answer = await target.answer(name, with: credentials)
            guard let self = self else { return }
            self.queue.async { self.answered(answer, to: id) }
        }
        let deadline = DispatchWorkItem { [weak self] in self?.deadlinePassed(id) }
        inFlight = InFlight(id: id, name: name, task: task, deadline: deadline)
        queue.asyncAfter(deadline: .now() + timings.deadline(for: name), execute: deadline)
    }

    private func currentDriver() -> SiteDriver {
        dispatchPrecondition(condition: .onQueue(queue))
        if let driver = driver { return driver }
        log(.info, "a new driver, signed out")
        let made = makeDriver()
        driver = made
        return made
    }

    private func answered(_ answer: HelperAnswer, to id: String) {
        dispatchPrecondition(condition: .onQueue(queue))
        // A driver discarded at its deadline still answers, its cancelled request ending: taken, that answer would be
        // read as the answer to the request now in flight.
        guard let request = inFlight, request.id == id else {
            log(.info, "\(id) was answered after it was given up, so the answer is dropped")
            return
        }
        request.deadline.cancel()
        inFlight = nil
        log(.info, "\(id): \(describe(answer))")
        // Any answer to a sync pays a sync owed: the driver reads the timecard itself before any punch.
        if request.name == .sync { syncOwed = false }
        guard var current = turn else { return }
        let next = current.answered(answer, session: &session)
        turn = current
        deliver(act(on: next, for: current))
    }

    /// No answer in time: the driver is discarded with its session, and its request, maybe carried out, is cancelled.
    /// Nothing more is sent on it, so the turn settles now, and the sync owed goes to a new driver.
    private func deadlinePassed(_ id: String) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let request = inFlight, request.id == id else { return }
        log(.error, "no answer to \(id) in \(timings.deadline(for: request.name)) s, so its driver is discarded")
        request.task.cancel()
        inFlight = nil
        driver = nil
        session.reset()
        guard let current = turn else { return }
        deliver(act(on: current.discarded(), for: current))
    }

    private func loadCredentials(forTurn number: Int) {
        dispatchPrecondition(condition: .onQueue(queue))
        let provider = credentials
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = provider()
            guard let self = self else { return }
            self.queue.async { self.credentialsLoaded(loaded, forTurn: number) }
        }
    }

    private func credentialsLoaded(_ loaded: HelperCredentials?, forTurn number: Int) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard var current = turn, current.number == number else { return }
        let next = current.credentialsLoaded(loaded)
        turn = current
        deliver(act(on: next, for: current))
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

    private func describe(_ answer: HelperAnswer) -> String {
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
    ///   - credentials: called off main and off the queue at each turn's start, once the session lets it through. It may
    ///     block (the keychain), and must touch nothing main owns.
    ///   - log: called on the queue's own thread and the driver's, never with a secret.
    ///   - onEvent: called on main.
    public convenience init(
        site: SiteAddresses,
        credentials: @escaping () -> HelperCredentials?,
        log: @escaping @Sendable (HelperLogLevel, String) -> Void,
        onEvent: @escaping (HelperEvent) -> Void
    ) {
        self.init(site: site, timings: .http, credentials: credentials, log: log, onEvent: onEvent)
    }

    convenience init(
        site: SiteAddresses,
        timings: HelperTimings,
        credentials: @escaping () -> HelperCredentials?,
        log: @escaping @Sendable (HelperLogLevel, String) -> Void,
        onEvent: @escaping (HelperEvent) -> Void
    ) {
        self.init(
            makeDriver: { HTTPSiteDriver(site: site, bound: timings.request, log: log) },
            credentials: credentials,
            timings: timings,
            log: log,
            onEvent: onEvent
        )
    }
}
