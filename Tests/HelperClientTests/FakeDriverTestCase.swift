import XCTest
@testable import HelperClient

/// Drives a HelperQueue over fake drivers: each request any of them gets is answered by the next step of a plan the test
/// writes. Every completion and event must arrive on main, and is recorded in the order heard; every request is recorded
/// with the driver that got it, and every read of the store is counted.
class FakeDriverTestCase: XCTestCase {
    enum Heard: Equatable {
        case event(HelperEvent)
        case outcome(String, HelperOutcome)
    }

    /// How the request a step meets is answered.
    enum Step {
        case answer(HelperAnswer)
        case answerAfter(TimeInterval, HelperAnswer)
        /// Never answered until its Task is cancelled, then answered the seconds given later: too late to be taken.
        case hangThenAnswer(HelperAnswer, lateBy: TimeInterval)
    }

    struct Request {
        let driver: Int
        let name: HelperRequestName
        let credentials: HelperCredentials
    }

    static let storedCredentials = HelperCredentials(
        login: "employee-1", password: "correct-horse-battery-staple", browserID: "browser-1"
    )

    private(set) var queue: HelperQueue<String>!
    private(set) var heard: [Heard] = []
    /// The callers each completion heard with its outcome, by its label.
    private(set) var callersHeard: [String: [String]] = [:]
    private var script: Script!
    private let lock = NSLock()
    private var logLines: [String] = []
    private var reads = 0

    override func tearDown() {
        queue?.stop()
        // The queue's log is the one account of what the queue and its drivers did.
        if let run = testRun, run.totalFailureCount > 0 {
            print("The queue's log:\n" + logs.joined(separator: "\n"))
        }
        super.tearDown()
    }

    /// A queue on fake drivers, which follow the plan.
    func startQueue(
        plan steps: [Step],
        timings: HelperTimings = .quick,
        credentials: @escaping () -> HelperCredentials? = { FakeDriverTestCase.storedCredentials }
    ) {
        let script = Script(steps)
        self.script = script
        var made = 0
        queue = HelperQueue(
            makeDriver: {
                made += 1
                return FakeDriver(number: made, script: script)
            },
            credentials: { [weak self] in
                self?.counted()
                return credentials()
            },
            timings: timings,
            log: { [weak self] _, message in self?.record(message) },
            onEvent: { [weak self] event in
                dispatchPrecondition(condition: .onQueue(.main))
                self?.heard.append(.event(event))
            }
        )
    }

    /// Runs the command. The expectation is fulfilled when its completion is called; the outcome is heard under the
    /// label, the command's name unless one is given, which is also the caller's tag.
    func ask(_ command: HelperCommand, as label: String? = nil) -> XCTestExpectation {
        let label = label ?? command.rawValue
        let answered = XCTestExpectation(description: "\(label) answered")
        queue.run(command, for: label) { [weak self] outcome, callers in
            dispatchPrecondition(condition: .onQueue(.main))
            self?.heard.append(.outcome(label, outcome))
            self?.callersHeard[label] = callers
            answered.fulfill()
        }
        return answered
    }

    func outcome(_ label: String) -> HelperOutcome? {
        for entry in heard {
            if case .outcome(label, let outcome) = entry { return outcome }
        }
        return nil
    }

    /// The labels, in the order their outcomes were heard.
    var outcomeOrder: [String] {
        heard.compactMap { entry -> String? in
            guard case .outcome(let label, _) = entry else { return nil }
            return label
        }
    }

    /// The requests the drivers got, in order.
    var requests: [Request] {
        script.requests
    }

    /// The names of the requests the drivers got, in order.
    func namesSent() -> [String] {
        requests.map { $0.name.rawValue }
    }

    /// The driver that got each request, by the order it was made, from 1.
    func driversUsed() -> [Int] {
        requests.map { $0.driver }
    }

    /// How many times the queue read the store.
    var storeReads: Int {
        lock.lock()
        defer { lock.unlock() }
        return reads
    }

    var logs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return logLines
    }

    /// Serves main for a while with nothing expected, so that anything the queue would still do has time to show.
    func letRun(for seconds: TimeInterval) {
        let nothing = XCTestExpectation(description: "nothing expected")
        nothing.isInverted = true
        wait(for: [nothing], timeout: seconds)
    }

    /// Serves main until the condition holds, checking every 50 ms for at most the seconds given; whether it held.
    func waitUntil(seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
        let giveUp = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < giveUp else { return false }
            letRun(for: 0.05)
        }
        return true
    }

    /// Today's row with these times, read when syncedAt says.
    func timecard(in clockedIn: String?, out clockedOut: String?, syncedAt: String = "2026-11-24T09:00:00.000Z") -> Timecard {
        Timecard(date: "2026-11-24", isWorkingDay: true, clockedInAt: clockedIn, clockedOutAt: clockedOut, syncedAt: syncedAt)
    }

    /// A step answering ok, with the timecard read if there is one.
    func ok(_ read: Timecard? = nil) -> Step {
        .answer(.ok(read))
    }

    /// A step answering failed with the code, with the timecard read if there is one.
    func failed(_ code: HelperErrorCode, _ read: Timecard? = nil) -> Step {
        .answer(.failed(code, read))
    }

    /// The sign-in a signed-out session sends before its command, accepted.
    var signIn: Step {
        .answer(.ok(nil))
    }

    private func counted() {
        lock.lock()
        defer { lock.unlock() }
        reads += 1
    }

    private func record(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        logLines.append(message)
    }
}

/// The plan, shared by every fake the test's queue makes, and the requests they got.
private final class Script {
    private let lock = NSLock()
    private var steps: [FakeDriverTestCase.Step]
    private var made: [FakeDriverTestCase.Request] = []

    init(_ steps: [FakeDriverTestCase.Step]) {
        self.steps = steps
    }

    var requests: [FakeDriverTestCase.Request] {
        lock.lock()
        defer { lock.unlock() }
        return made
    }

    /// Records the request, and gives the plan's next step; nil when the plan has none left.
    func step(for request: FakeDriverTestCase.Request) -> FakeDriverTestCase.Step? {
        lock.lock()
        defer { lock.unlock() }
        made.append(request)
        return steps.isEmpty ? nil : steps.removeFirst()
    }
}

private final class FakeDriver: SiteDriver {
    private let number: Int
    private let script: Script

    init(number: Int, script: Script) {
        self.number = number
        self.script = script
    }

    func answer(_ request: HelperRequestName, with credentials: HelperCredentials) async -> HelperAnswer {
        let made = FakeDriverTestCase.Request(driver: number, name: request, credentials: credentials)
        guard let step = script.step(for: made) else {
            XCTFail("the plan has no step left for \(request.rawValue)")
            return .failed(.unknown, nil)
        }
        switch step {
        case .answer(let answer):
            return answer
        case .answerAfter(let seconds, let answer):
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return answer
        case .hangThenAnswer(let answer, let lateBy):
            // Throws at once on the queue's cancel.
            try? await Task.sleep(nanoseconds: 3_600 * 1_000_000_000)
            await pause(lateBy)
            return answer
        }
    }

    /// A wait a cancel doesn't cut short, as Task.sleep's would be.
    private func pause(_ seconds: TimeInterval) async {
        await withCheckedContinuation { (resumed: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { resumed.resume() }
        }
    }
}

extension HelperTimings {
    /// Deadlines of seconds, not minutes.
    static let quick = HelperTimings(request: 3, authenticate: 3, sync: 3, clock: 3)
    /// Deadlines a hang reaches soon.
    static let oneSecond = HelperTimings(request: 1, authenticate: 1, sync: 1, clock: 1)
}
