import XCTest
@testable import HelperClient

/// Runs remote-emulator, the mock King of Time, for a test class: one mock on a free port of 127.0.0.1, its state
/// emptied before each test and set through its writer script (the one owner of the state's format), and what it
/// logged kept, for what it was sent. Node is asdf's install of the version the repo's .tool-versions names when the
/// Mac has it, else asdf's other nodejs installs, the highest version first, else the first node in the test process's
/// PATH, then /opt/homebrew/bin/node, then /usr/local/bin/node: the mock uses nothing version-specific. asdf's shims
/// are never taken: a shim runs only the pinned version, so it refuses when that install is missing. With none, a test
/// fails, naming every place it looked.
class RemoteEmulatorTestCase: XCTestCase {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static var mock: Process?
    private static var port = 0
    private static let stateFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("remote-emulator-\(UUID().uuidString)")
    private static let said = Lines()
    private var saidBefore = 0

    static let credentials = HelperCredentials(
        login: "employee-7731", password: "correct-horse-battery-staple", browserID: "browser-5c1d"
    )

    override func setUpWithError() throws {
        try super.setUpWithError()
        if Self.mock == nil { try Self.startMock() }
        for file in (try? FileManager.default.contentsOfDirectory(at: Self.stateFolder, includingPropertiesForKeys: nil)) ?? [] {
            try FileManager.default.removeItem(at: file)
        }
        saidBefore = Self.said.count
    }

    override class func tearDown() {
        mock?.terminate()
        mock = nil
        super.tearDown()
    }

    /// The mock's site.
    var site: SiteAddresses {
        try! SiteAddresses(
            recorder: URL(string: "http://127.0.0.1:\(Self.port)/recorder/")!,
            admin: URL(string: "http://127.0.0.1:\(Self.port)/admin")!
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
        Self.said.since(saidBefore).filter { $0.hasSuffix(text) }.count
    }

    /// A driver for the mock, each request bounded as given, and what it logged.
    func driver(bound: TimeInterval = 5) -> (HTTPSiteDriver, Lines) {
        let logged = Lines()
        return (HTTPSiteDriver(site: site, bound: bound, log: { _, line in logged.append(line) }), logged)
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
        let places = try nodePlaces()
        guard let node = places.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw NodeMissing(places: places)
        }
        return URL(fileURLWithPath: node)
    }

    private static func nodePlaces() throws -> [String] {
        let environment = ProcessInfo.processInfo.environment
        let asdf = environment["ASDF_DATA_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".asdf")
        let shims = asdf.appendingPathComponent("shims").path
        let path = (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/node" }
        return try (asdfNodes(in: asdf) + path + ["/opt/homebrew/bin/node", "/usr/local/bin/node"])
            .filter { URL(fileURLWithPath: $0).deletingLastPathComponent().path != shims }
    }

    private static func asdfNodes(in asdf: URL) throws -> [String] {
        let toolVersions = try String(contentsOf: repository.appendingPathComponent(".tool-versions"), encoding: .utf8)
        let line = toolVersions.split(separator: "\n").first { $0.hasPrefix("nodejs ") }
        let pinned = String(try XCTUnwrap(line?.split(separator: " ").last, ".tool-versions names no nodejs"))
        let installs = asdf.appendingPathComponent("installs/nodejs")
        let installed = try FileManager.default.fileExists(atPath: installs.path)
            ? FileManager.default.contentsOfDirectory(atPath: installs.path) : []
        let others = installed.filter { $0 != pinned }.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        return ([pinned] + others).map { installs.appendingPathComponent("\($0)/bin/node").path }
    }

    private static func startMock() throws {
        let process = Process()
        process.executableURL = try node()
        process.arguments = [repository.appendingPathComponent("scripts/serve-remote-emulator.js").path]
        process.currentDirectoryURL = repository
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { said.append(contentsOf: data) }
        }
        try FileManager.default.createDirectory(at: stateFolder, withIntermediateDirectories: true)
        try process.run()
        mock = process
        let giveUp = Date().addingTimeInterval(10)
        while port == 0, Date() < giveUp {
            port = said.since(0).compactMap { $0.components(separatedBy: "listening on ").last.flatMap { Int($0) } }.first ?? 0
            Thread.sleep(forTimeInterval: 0.05)
        }
        guard port != 0 else { throw MockDidNotStart() }
    }

    private struct MockDidNotStart: Error {}

    private struct NodeMissing: LocalizedError {
        let places: [String]
        var errorDescription: String? { "no node found; looked at \(places.joined(separator: ", "))" }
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
