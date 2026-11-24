import Foundation

/// Where to find the helper: node, the helper's cli.js, and the environment node runs with (never credentials).
public struct HelperLaunch {
    public let node: URL
    public let helper: URL
    public let environment: [String: String]

    public init(node: URL, helper: URL, environment: [String: String]) {
        self.node = node
        self.helper = helper
        self.environment = environment
    }
}

public enum HelperLogLevel {
    case error
    case info
    case verbose
}

/// The app's one way to the helper (src/contract.ts): it owns the helper process and sends its commands one at a time,
/// in arrival order, each carried to its outcome. Every entry point is safe from any thread and returns at once; every
/// completion and event arrives on main.
///
/// All its state lives on one serial queue, and nothing on that queue waits: a line, an output's end, an exit, a
/// deadline and the caller's credentials each arrive as an event naming the helper or request it is about, and one no
/// longer current is dropped. The decisions are each turn's (HelperTurn); this class does what they say.
public final class HelperQueue {
    private struct InFlight {
        let id: String
        let name: HelperRequestName
        let helper: HelperProcess
        let deadline: DispatchWorkItem
    }

    private let queue = DispatchQueue(label: "HelperClient.HelperQueue")
    private let credentials: () -> HelperCredentials?
    private let timings: HelperTimings
    private let log: (HelperLogLevel, String) -> Void
    private let onEvent: (HelperEvent) -> Void

    private var launch: HelperLaunch?
    private var waiting: [HelperTurn] = []
    private var turn: HelperTurn?
    private var inFlight: InFlight?
    /// The helper that takes the next request: nil when none is running, or the one running was stopped.
    private var helper: HelperProcess?
    /// Set when what the helper did is unknown; a sync goes before the next command until the helper answers one.
    private var syncOwed = false
    private var requestCount = 0
    private var turnCount = 0
    private var helperCount = 0

    /// - Parameters:
    ///   - launch: where node and the helper are; nil until the caller has found node (then `setLaunch`).
    ///   - credentials: called off main and off the queue when the helper asks to sign in again. It may block (the
    ///     keychain), and must touch nothing main owns.
    ///   - log: called on the queue's own thread, never with a request line.
    ///   - onEvent: called on main.
    public init(
        launch: HelperLaunch?,
        credentials: @escaping () -> HelperCredentials?,
        timings: HelperTimings = .contract,
        log: @escaping (HelperLogLevel, String) -> Void,
        onEvent: @escaping (HelperEvent) -> Void
    ) {
        self.launch = launch
        self.credentials = credentials
        self.timings = timings
        self.log = log
        self.onEvent = onEvent
    }

    /// Queues the command; its completion is called once, on main.
    public func run(_ command: HelperCommand, completion: @escaping (HelperOutcome) -> Void) {
        queue.async { self.enqueue(command, completion) }
    }

    /// Where node and the helper are from the next helper start on. The helper already running keeps going.
    public func setLaunch(_ launch: HelperLaunch?) {
        queue.async { self.replaceLaunch(launch) }
    }

    /// Answers every waiting command cancelled and closes the helper's stdin: the command in flight is answered, and the
    /// next command starts a fresh helper. Before a quit, and after the credentials change.
    public func stop() {
        queue.async { self.stopOnQueue() }
    }

    private func replaceLaunch(_ launch: HelperLaunch?) {
        dispatchPrecondition(condition: .onQueue(queue))
        self.launch = launch
    }

    private func enqueue(_ command: HelperCommand, _ completion: @escaping (HelperOutcome) -> Void) {
        dispatchPrecondition(condition: .onQueue(queue))
        // Only the last waiting turn is joined: behind any other command, a joining caller would hear a timecard read
        // before a command it queued behind.
        if command == .sync, waiting.last?.command == .sync {
            waiting[waiting.count - 1].completions.append(completion)
        } else {
            turnCount += 1
            waiting.append(HelperTurn(number: turnCount, command: command, completions: [completion]))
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
        if let stopped = helper {
            log(.info, "stopping the helper (pid \(stopped.pid)): its input is closed")
            stopped.closeInput()
            helper = nil
            if inFlight?.helper !== stopped { endUnlessItExits(stopped) }
        }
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
            waiting.insert(HelperTurn(number: turnCount, command: .sync, completions: []), at: 0)
        }
        var next = waiting.removeFirst()
        let step = next.start()
        turn = next
        return [reported(.running(next.command))] + act(on: step, for: next)
    }

    /// Does what the turn decided.
    private func act(on next: HelperTurn.Next, for current: HelperTurn) -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(queue))
        switch next {
        case .sendCommand:
            return send(HelperRequestName(current.command), credentials: nil, for: current)
        case .loadCredentials:
            loadCredentials(forTurn: current.number)
            return []
        case .sendAuthenticate(let credentials):
            return send(.authenticate, credentials: credentials, for: current)
        case .followUpSync:
            turn = nil
            turnCount += 1
            waiting.insert(HelperTurn(number: turnCount, followingUp: current), at: 0)
            return startNextTurn()
        case .end(let outcome, let owesSync):
            turn = nil
            if owesSync { syncOwed = true }
            return current.calls(for: outcome) + startNextTurn()
        }
    }

    /// Sends the request to the helper taking requests, starting one when none is.
    private func send(_ name: HelperRequestName, credentials: HelperCredentials?, for current: HelperTurn) -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(queue))
        requestCount += 1
        let id = "\(name.rawValue)-\(requestCount)"
        log(.info, "sending \(id)")
        let line = HelperRequest(id: id, name: name, credentials: credentials).line()
        return write(line, id: id, name: name, for: current, isRetry: false)
    }

    /// Writes the request's line and arms its deadline. A write fails only when the helper is already gone, so the
    /// request never reached it: it is written once more, to a fresh helper.
    private func write(_ line: Data, id: String, name: HelperRequestName, for current: HelperTurn, isRetry: Bool) -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let target = helperTakingRequests() else {
            return act(on: current.helperCouldNotStart(), for: current)
        }
        let deadline = DispatchWorkItem { [weak self, weak target] in
            guard let self = self, let target = target else { return }
            self.deadlinePassed(id, at: target)
        }
        inFlight = InFlight(id: id, name: name, helper: target, deadline: deadline)
        queue.asyncAfter(deadline: .now() + timings.deadline(for: name), execute: deadline)
        do {
            try target.write(line)
            return []
        } catch {
            guard !isRetry else {
                log(.error, "could not send \(id), so the helper is ended: \(error.localizedDescription)")
                return endHelper(target)
            }
            log(.error, "could not send \(id), the helper being gone, so it goes to a fresh one: \(error.localizedDescription)")
            deadline.cancel()
            inFlight = nil
            drop(target)
            return write(line, id: id, name: name, for: current, isRetry: true)
        }
    }

    /// The helper that takes the next request, started when none is running. One that died while idle can still be the
    /// current helper here, its exit queued behind this command: it is dropped.
    private func helperTakingRequests() -> HelperProcess? {
        dispatchPrecondition(condition: .onQueue(queue))
        if let current = helper {
            if current.isRunning { return current }
            log(.info, "the helper (pid \(current.pid)) is gone, so a fresh one is started")
            drop(current)
        }
        return startHelper()
    }

    private func startHelper() -> HelperProcess? {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let launch = self.launch else {
            log(.error, "no node to start the helper with")
            return nil
        }
        helperCount += 1
        let started = HelperProcess(
            number: helperCount,
            events: queue,
            log: log,
            onLine: { [weak self] source, line in self?.received(line, from: source) },
            onOutputEnd: { [weak self] source in self?.outputEnded(source) },
            onExit: { [weak self] source in self?.exited(source) }
        )
        do {
            try started.start(launch)
        } catch {
            log(.error, "could not start node at \(launch.node.path): \(error.localizedDescription)")
            return nil
        }
        log(.info, "started the helper (pid \(started.pid))")
        helper = started
        return started
    }

    private func received(_ line: Data, from source: HelperProcess) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !source.isEnding else { return }
        guard let request = inFlight, request.helper === source else {
            log(.error, "the helper wrote with nothing asked of it, so it is ended: \(text(line))")
            deliver(endHelper(source))
            return
        }
        guard let response = HelperResponse.decode(line), response.id == request.id,
              request.name.allows(response.answer) else {
            log(.error, "not an answer to \(request.id), so the helper is ended: \(text(line))")
            deliver(endHelper(source))
            return
        }
        request.deadline.cancel()
        inFlight = nil
        log(.info, "\(request.id): \(describe(response.answer))")
        // A stopped helper's last answer: it gets no further request.
        if source.inputClosed { endUnlessItExits(source) }
        // Any answer to a sync pays a sync owed: the helper reads the timecard itself before any click.
        if request.name == .sync { syncOwed = false }
        guard var current = turn else { return }
        let next = current.answered(response.answer, by: source.number)
        turn = current
        var calls: [() -> Void] = []
        if let timecard = response.answer.timecard { calls.append(reported(.timecard(timecard))) }
        deliver(calls + act(on: next, for: current))
    }

    /// Every line the helper wrote has been read. Unasked, that ends the turn it had in flight; a helper being ended
    /// settles on its exit instead.
    private func outputEnded(_ source: HelperProcess) {
        dispatchPrecondition(condition: .onQueue(queue))
        if helper === source { helper = nil }
        guard !source.isEnding, let request = inFlight, request.helper === source else { return }
        log(.error, "the helper's output ended during \(request.id)")
        deliver(settleHelperEnded())
    }

    private func exited(_ source: HelperProcess) {
        dispatchPrecondition(condition: .onQueue(queue))
        if helper === source { helper = nil }
        guard let request = inFlight, request.helper === source else { return }
        guard !source.isEnding else {
            log(.error, "the helper was ended during \(request.id)")
            deliver(settleHelperEnded())
            return
        }
        // Exited unasked, it may still have an answer in its output, all read only at the output's end; a child it left
        // holding its stdout keeps that end off, so the wait for it is bounded.
        let id = request.id
        queue.asyncAfter(deadline: .now() + timings.browserClose) { [weak self, weak source] in
            guard let self = self, let source = source else { return }
            self.outputDidNotEnd(source, during: id)
        }
    }

    private func outputDidNotEnd(_ source: HelperProcess, during id: String) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let request = inFlight, request.id == id, request.helper === source else { return }
        log(.error, "the helper exited during \(id), and its output did not end in \(timings.browserClose) s")
        deliver(endHelper(source))
    }

    private func deadlinePassed(_ id: String, at source: HelperProcess) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let request = inFlight, request.id == id, request.helper === source else { return }
        log(.error, "no answer to \(id) in \(timings.deadline(for: request.name)) s, so the helper is ended")
        deliver(endHelper(source))
    }

    /// Stops reading it and ends it. A turn it had in flight settles on its exit, at once if it has already exited.
    private func endHelper(_ ending: HelperProcess) -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(queue))
        drop(ending)
        guard !ending.isRunning, let request = inFlight, request.helper === ending else { return [] }
        return settleHelperEnded()
    }

    /// Stops reading the helper, and ends it if it is still running.
    private func drop(_ dropped: HelperProcess) {
        dispatchPrecondition(condition: .onQueue(queue))
        if helper === dropped { helper = nil }
        dropped.end(killAfter: timings.browserClose)
    }

    /// A stopped helper with nothing left to answer closes its browser and exits by itself, in a time the contract
    /// bounds; one still running after that is ended.
    private func endUnlessItExits(_ stopped: HelperProcess) {
        dispatchPrecondition(condition: .onQueue(queue))
        queue.asyncAfter(deadline: .now() + timings.shutdown) { [weak self, weak stopped] in
            guard let self = self, let stopped = stopped, stopped.isRunning else { return }
            self.log(.error, "the stopped helper (pid \(stopped.pid)) did not exit in \(self.timings.shutdown) s, so it is ended")
            stopped.end(killAfter: self.timings.browserClose)
        }
    }

    private func settleHelperEnded() -> [() -> Void] {
        dispatchPrecondition(condition: .onQueue(queue))
        guard let request = inFlight, let current = turn else { return [] }
        request.deadline.cancel()
        inFlight = nil
        return act(on: current.helperEnded(), for: current)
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

    /// One hop to main for everything an event produced, in order: a timecard before the completion that read it.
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

    private func text(_ line: Data) -> String {
        String(decoding: line, as: UTF8.self)
    }
}
