import XCTest
@testable import HelperClient

/// Runs remote-emulator, the mock King of Time, for a test class: one mock on a free port of 127.0.0.1, its state
/// emptied before each test and set through its writer script (the one owner of the state's format), and what it
/// logged kept, for what it was sent. Node is asdf's install of the version the repo's .tool-versions pins, nothing
/// else: without it a test fails, saying to run `asdf install` in the repo.
class RemoteEmulatorTestCase: XCTestCase {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static var running: Mock?
    private static let stateFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("remote-emulator-\(UUID().uuidString)")
    private var mock: Mock!
    private var saidBefore = 0

    static let credentials = HelperCredentials(
        login: "employee-7731", password: "correct-horse-battery-staple", browserID: "browser-5c1d"
    )
    /// Where the drivers and queues made here keep an admin answer they couldn't read.
    static let unrecognisedAnswerFile = FileManager.default.temporaryDirectory
        .appendingPathComponent("remote-emulator-\(UUID().uuidString)-last-unrecognised-answer.html")

    override func setUpWithError() throws {
        try super.setUpWithError()
        if Self.running == nil { Self.running = try Self.startMock() }
        mock = Self.running
        for file in (try? FileManager.default.contentsOfDirectory(at: Self.stateFolder, includingPropertiesForKeys: nil)) ?? [] {
            try FileManager.default.removeItem(at: file)
        }
        fence()
        saidBefore = mock.said.count
    }

    override class func tearDown() {
        running?.process.terminate()
        running = nil
        super.tearDown()
    }

    /// The mock's site: its login host is this machine's other name.
    var site: SiteAddresses {
        try! SiteAddresses(
            recorder: URL(string: "http://127.0.0.1:\(mock.port)/recorder/")!,
            admin: URL(string: "http://127.0.0.1:\(mock.port)/admin")!,
            login: URL(string: "http://localhost:\(mock.port)/admin")!
        )
    }

    /// Sets the mock's state: the writer script's arguments.
    func mockState(_ arguments: String...) throws {
        let writer = Process()
        writer.executableURL = try Self.node()
        writer.arguments = [Self.repository.appendingPathComponent("scripts/write-remote-emulator-state.js").path] + arguments
        writer.environment = Self.environment
        writer.standardOutput = FileHandle.nullDevice
        try writer.run()
        writer.waitUntilExit()
        XCTAssertEqual(writer.terminationStatus, 0, "the mock's state: \(arguments)")
    }

    /// How many lines the mock logged in this test ending with the text.
    func mockSaid(_ text: String) -> Int {
        fence()
        return mock.said.since(saidBefore).filter { $0.hasSuffix(text) }.count
    }

    /// Waits for every line the mock has logged. Its lines come through a pipe, read on another thread, so one may
    /// still be on its way when it is counted. The mock logs each request as it comes, and its lines arrive in the order
    /// written: once the line of a request sent now has come, every line before it has too.
    private func fence() {
        let id = UUID().uuidString
        do {
            _ = try Data(contentsOf: URL(string: "http://127.0.0.1:\(mock.port)/__fence/\(id)")!)
        } catch {
            return XCTFail("the mock did not answer the fence: \(error)")
        }
        let line = "[remote-emulator] GET /__fence/\(id)"
        let giveUp = Date().addingTimeInterval(5)
        while !mock.said.all.contains(line) {
            guard Date() < giveUp else { return XCTFail("the mock's line for the fence did not come in 5 s") }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    /// The command's outcome, run on the queue and waited for.
    func outcome(of command: HelperCommand, on queue: HelperQueue<String>) -> HelperOutcome? {
        let answered = expectation(description: "\(command.rawValue) answered")
        var heard: HelperOutcome?
        queue.run(command, for: command.rawValue) { outcome, _ in
            heard = outcome
            answered.fulfill()
        }
        wait(for: [answered], timeout: 30)
        return heard
    }

    /// A driver for the mock, each request bounded as given, and what it logged.
    func driver(bound: TimeInterval = 5) -> (HTTPSiteDriver, Lines) {
        let logged = Lines()
        let driver = HTTPSiteDriver(
            site: site, bound: bound, unrecognisedAnswerFile: Self.unrecognisedAnswerFile,
            log: { _, line in logged.append(line) }
        )
        return (driver, logged)
    }

    /// Today's HH:mm on the Mac's clock, as the mock lands a punch.
    var now: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date())
    }

    private static var environment: [String: String] {
        ProcessInfo.processInfo.environment.merging(["MOCK_PORT": "0", "MOCK_STATE_DIR": stateFolder.path]) { $1 }
    }

    private static func node() throws -> URL {
        let versions = try String(contentsOf: repository.appendingPathComponent(".tool-versions"), encoding: .utf8)
        let line = versions.split(separator: "\n").first { $0.hasPrefix("nodejs ") }
        let version = try XCTUnwrap(line?.split(separator: " ").last, ".tool-versions names no nodejs")
        let asdf = ProcessInfo.processInfo.environment["ASDF_DATA_DIR"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".asdf").path
        let node = URL(fileURLWithPath: asdf).appendingPathComponent("installs/nodejs/\(version)/bin/node")
        guard FileManager.default.isExecutableFile(atPath: node.path) else {
            throw NodeMissing(path: node.path)
        }
        return node
    }

    /// One run of the mock, a test class's own: nothing of one class's run (its port, its lines) reaches the next.
    private struct Mock {
        let process: Process
        let port: Int
        let said: Lines
    }

    private static func startMock() throws -> Mock {
        let process = Process()
        process.executableURL = try node()
        process.arguments = [repository.appendingPathComponent("scripts/serve-remote-emulator.js").path]
        process.currentDirectoryURL = repository
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let said = Lines()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { said.append(contentsOf: data) }
        }
        try FileManager.default.createDirectory(at: stateFolder, withIntermediateDirectories: true)
        try process.run()
        let giveUp = Date().addingTimeInterval(10)
        var port = 0
        while port == 0, process.isRunning, Date() < giveUp {
            port = said.all.compactMap { $0.components(separatedBy: "listening on ").last.flatMap { Int($0) } }.first ?? 0
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard port != 0 else {
            let exitStatus = process.isRunning ? nil : process.terminationStatus
            process.terminate()
            throw MockDidNotStart(node: process.executableURL?.path ?? "", exitStatus: exitStatus)
        }
        return Mock(process: process, port: port, said: said)
    }

    private struct MockDidNotStart: LocalizedError {
        let node: String
        /// nil when node was still running, its port not named, as the start gave up.
        let exitStatus: Int32?
        var errorDescription: String? {
            let end = exitStatus.map { "exited with status \($0)" } ?? "named no port in 10 s"
            return "the mock did not start: \(node) \(end)"
        }
    }

    private struct NodeMissing: LocalizedError {
        let path: String
        var errorDescription: String? { "no node at \(path): run `asdf install` in \(RemoteEmulatorTestCase.repository.path)" }
    }
}

/// Lines logged from another thread, kept in order.
final class Lines {
    private let lock = NSLock()
    private var lines: [String] = []
    private var partial = Data()

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return lines.count
    }

    var all: [String] { since(0) }

    func since(_ index: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(lines.dropFirst(index))
    }

    func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        lines.append(line)
    }

    func append(contentsOf data: Data) {
        lock.lock()
        defer { lock.unlock() }
        partial.append(data)
        while let end = partial.firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(String(decoding: partial[partial.startIndex..<end], as: UTF8.self))
            partial.removeSubrange(partial.startIndex...end)
        }
    }
}
