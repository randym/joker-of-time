import XCTest
@testable import HelperClient

/// Drives a HelperQueue against fake-helper.sh, which /bin/sh runs in node's place: each request a fake reads is
/// answered by the next step of a plan the test writes (the script's header lists the steps). Every completion and
/// event must arrive on main, and is recorded in the order heard.
class FakeHelperTestCase: XCTestCase {
    enum Heard: Equatable {
        case event(HelperEvent)
        case outcome(String, HelperOutcome)
    }

    static let storedCredentials = HelperCredentials(login: "employee-1", password: "correct-horse-battery-staple")

    private static let fakeHelper = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("fake-helper.sh")

    private(set) var queue: HelperQueue!
    /// The plan file. The fakes keep their step counter beside it, and the requests they read.
    private(set) var plan: URL!
    private(set) var heard: [Heard] = []
    private let logLock = NSLock()
    private var logLines: [String] = []

    override func tearDown() {
        queue?.stop()
        releaseHeldHelpers()
        // The queue's log is the one account of what the helper and the queue did.
        if let run = testRun, run.totalFailureCount > 0 {
            print("The queue's log, the plan at \(plan?.path ?? "none"):\n" + logs.joined(separator: "\n"))
        }
        super.tearDown()
    }

    /// Writes the plan, one step a line, in a fresh folder, and returns the launch that runs the fake on it.
    func writePlan(_ steps: [String]) throws -> HelperLaunch {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("HelperClientTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let plan = folder.appendingPathComponent("plan")
        try steps.map { $0 + "\n" }.joined().write(to: plan, atomically: true, encoding: .utf8)
        self.plan = plan
        var environment = ProcessInfo.processInfo.environment
        environment["FAKE_HELPER_PLAN"] = plan.path
        return HelperLaunch(node: URL(fileURLWithPath: "/bin/sh"), helper: Self.fakeHelper, environment: environment)
    }

    /// A queue on the fake, which follows the plan.
    func startQueue(
        plan steps: [String],
        timings: HelperTimings = .quick,
        credentials: @escaping () -> HelperCredentials? = { FakeHelperTestCase.storedCredentials }
    ) throws {
        startQueue(launch: try writePlan(steps), timings: timings, credentials: credentials)
    }

    /// A queue on the launch given.
    func startQueue(
        launch: HelperLaunch?,
        timings: HelperTimings = .quick,
        credentials: @escaping () -> HelperCredentials? = { FakeHelperTestCase.storedCredentials }
    ) {
        queue = HelperQueue(
            launch: launch,
            credentials: credentials,
            timings: timings,
            log: { [weak self] _, message in self?.record(message) },
            onEvent: { [weak self] event in
                dispatchPrecondition(condition: .onQueue(.main))
                self?.heard.append(.event(event))
            }
        )
    }

    /// Runs the command. The expectation is fulfilled when its completion is called; the outcome is heard under the
    /// label, the command's name unless one is given.
    func ask(_ command: HelperCommand, as label: String? = nil) -> XCTestExpectation {
        let label = label ?? command.rawValue
        let answered = XCTestExpectation(description: "\(label) answered")
        queue.run(command) { [weak self] outcome in
            dispatchPrecondition(condition: .onQueue(.main))
            self?.heard.append(.outcome(label, outcome))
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

    var reportedTimecards: [Timecard] {
        heard.compactMap { entry -> Timecard? in
            guard case .event(.timecard(let timecard)) = entry else { return nil }
            return timecard
        }
    }

    /// The names of the requests the fakes read, in order.
    func namesRead() -> [String] {
        requestsRead().map { $0.name }
    }

    /// The pid of the fake that read each request, in order.
    func pidsRead() -> [Int32] {
        requestsRead().map { $0.pid }
    }

    var logs: [String] {
        logLock.lock()
        defer { logLock.unlock() }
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

    /// Lets every fake that holds on after its input ends (the plan's hold step) exit.
    func releaseHeldHelpers() {
        guard let plan = plan else { return }
        FileManager.default.createFile(atPath: plan.appendingPathExtension("release").path, contents: nil)
    }

    /// Today's row with these times, read when syncedAt says.
    func timecard(in clockedIn: String?, out clockedOut: String?, syncedAt: String = "2026-11-24T09:00:00.000Z") -> Timecard {
        Timecard(date: "2026-11-24", isWorkingDay: true, clockedInAt: clockedIn, clockedOutAt: clockedOut, syncedAt: syncedAt)
    }

    /// A step answering ok, with the timecard read if there is one.
    func ok(_ read: Timecard? = nil) -> String {
        response(#""ok":true"#, read)
    }

    /// A step answering failed with the code, with the timecard read if there is one.
    func failed(_ code: HelperErrorCode, _ read: Timecard? = nil) -> String {
        response(#""ok":false,"error":"\#(code.rawValue)""#, read)
    }

    private func response(_ fields: String, _ read: Timecard?) -> String {
        let timecard = read.map { #","timecard":\#(json($0))"# } ?? ""
        return #"{"id":"@ID@",\#(fields)\#(timecard)}"#
    }

    /// As the helper writes it (src/contract.ts, Timecard), not as our own encoder would.
    private func json(_ timecard: Timecard) -> String {
        func quoted(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        return #"{"date":"\#(timecard.date)","isWorkingDay":\#(timecard.isWorkingDay),"#
            + #""clockedInAt":\#(quoted(timecard.clockedInAt)),"clockedOutAt":\#(quoted(timecard.clockedOutAt)),"#
            + #""syncedAt":"\#(timecard.syncedAt)"}"#
    }

    private func requestsRead() -> [(pid: Int32, name: String)] {
        guard let read = try? String(contentsOf: plan.appendingPathExtension("read"), encoding: .utf8) else { return [] }
        return read.split(separator: "\n").map { line in
            let fields = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            return (Int32(fields[0]) ?? 0, fields.count > 1 ? String(fields[1]) : "")
        }
    }

    private func record(_ message: String) {
        logLock.lock()
        defer { logLock.unlock() }
        logLines.append(message)
    }
}

extension HelperTimings {
    /// Deadlines and waits of seconds, not minutes.
    static let quick = HelperTimings(authenticate: 3, sync: 3, clock: 3, browserClose: 1, shutdown: 1)
}
