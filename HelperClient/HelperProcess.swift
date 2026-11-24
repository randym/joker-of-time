import Foundation

/// One run of the helper, `<node> <cli.js>`: a line in per request, whole lines out, its stderr logged. Its events (a
/// line, the end of its output, its exit) are handed to the queue's serial queue, each naming this process.
final class HelperProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let events: DispatchQueue
    private let log: (HelperLogLevel, String) -> Void
    private let onLine: (HelperProcess, Data) -> Void
    private let onOutputEnd: (HelperProcess) -> Void
    private let onExit: (HelperProcess) -> Void
    private var outputLines = LineBuffer()
    private var errorLines = LineBuffer()
    /// Which of the queue's helpers this is, counted from its first: unlike a pid, never used again.
    let number: Int
    /// Set once the queue decides to end it: what it writes is no longer read as an answer.
    private(set) var isEnding = false
    /// Set once its stdin is closed: it gets no further request.
    private(set) var inputClosed = false

    init(
        number: Int,
        events: DispatchQueue,
        log: @escaping (HelperLogLevel, String) -> Void,
        onLine: @escaping (HelperProcess, Data) -> Void,
        onOutputEnd: @escaping (HelperProcess) -> Void,
        onExit: @escaping (HelperProcess) -> Void
    ) {
        self.number = number
        self.events = events
        self.log = log
        self.onLine = onLine
        self.onOutputEnd = onOutputEnd
        self.onExit = onExit
    }

    var isRunning: Bool {
        process.isRunning
    }

    var pid: Int32 {
        process.processIdentifier
    }

    /// Runs node with the helper's path as its one argument. Throws when node can't be run: missing, or not executable.
    func start(_ launch: HelperLaunch) throws {
        dispatchPrecondition(condition: .onQueue(events))
        process.executableURL = launch.node
        process.arguments = [launch.helper.path]
        process.environment = launch.environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // A write to a helper that has just died would otherwise raise SIGPIPE, which ends the app; with it off, the
        // write throws. Only this descriptor: the app's own signal handling is not the library's.
        if fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == -1 {
            log(.error, "could not turn SIGPIPE off for the helper's input (errno \(errno))")
        }
        process.terminationHandler = { [weak self] _ in
            guard let self = self else { return }
            self.events.async { self.exited() }
        }
        try process.run()
        read(output.fileHandleForReading) { helper, data in helper.receivedOutput(data) }
        read(errors.fileHandleForReading) { helper, data in helper.receivedErrors(data) }
    }

    func write(_ line: Data) throws {
        dispatchPrecondition(condition: .onQueue(events))
        try input.fileHandleForWriting.write(contentsOf: line)
    }

    /// Closes its stdin: the helper answers the request in flight, closes its browser and exits (src/contract.ts).
    func closeInput() {
        dispatchPrecondition(condition: .onQueue(events))
        inputClosed = true
        do {
            try input.fileHandleForWriting.close()
        } catch {
            log(.error, "could not close the helper's input: \(error.localizedDescription)")
        }
    }

    /// Terminates it, and kills it if it is still running once the grace has passed. The queue settles the turn on its
    /// exit, which the kill makes certain; the end of its output is not, while a child it started holds its stdout.
    func end(killAfter grace: TimeInterval) {
        dispatchPrecondition(condition: .onQueue(events))
        // A protocol fault and then the deadline can both end the same helper.
        guard !isEnding else { return }
        isEnding = true
        guard process.isRunning else { return }
        process.terminate()
        let process = self.process
        let log = self.log
        events.asyncAfter(deadline: .now() + grace) {
            guard process.isRunning else { return }
            log(.error, "the helper (pid \(process.processIdentifier)) did not exit \(grace) s after terminate: killing it")
            kill(process.processIdentifier, SIGKILL)
        }
    }

    /// Each read handler holds this process until its pipe ends, so a helper the queue has let go still has its output
    /// read to the end.
    private func read(_ handle: FileHandle, into receive: @escaping (HelperProcess, Data) -> Void) {
        handle.readabilityHandler = { [self] handle in
            let data = handle.availableData
            // Left set at the end of the pipe, the handler would be called for ever.
            if data.isEmpty { handle.readabilityHandler = nil }
            self.events.async { receive(self, data) }
        }
    }

    private func receivedOutput(_ data: Data) {
        dispatchPrecondition(condition: .onQueue(events))
        guard !data.isEmpty else {
            if let rest = outputLines.rest { log(.error, "the helper's output ended mid-line: \(text(rest))") }
            onOutputEnd(self)
            return
        }
        for line in outputLines.append(data) {
            onLine(self, line)
        }
    }

    private func receivedErrors(_ data: Data) {
        dispatchPrecondition(condition: .onQueue(events))
        guard !data.isEmpty else {
            if let rest = errorLines.rest { log(.verbose, "helper: \(text(rest))") }
            return
        }
        for line in errorLines.append(data) {
            log(.verbose, "helper: \(text(line))")
        }
    }

    private func exited() {
        dispatchPrecondition(condition: .onQueue(events))
        log(.info, "the helper (pid \(pid)) exited with status \(process.terminationStatus)")
        onExit(self)
    }

    private func text(_ bytes: Data) -> String {
        String(decoding: bytes, as: UTF8.self)
    }
}

/// Bytes read from a pipe, cut into whole lines: one read may end mid-line, or hold several lines.
struct LineBuffer {
    private var pending = Data()

    /// What is left after the last newline, for when the pipe has ended.
    var rest: Data? {
        pending.isEmpty ? nil : pending
    }

    mutating func append(_ data: Data) -> [Data] {
        // What was pending holds no newline: every one was cut when it arrived.
        var searchFrom = pending.endIndex
        pending.append(data)
        var lineStart = pending.startIndex
        var lines: [Data] = []
        while let newline = pending[searchFrom...].firstIndex(of: UInt8(ascii: "\n")) {
            lines.append(Data(pending[lineStart..<newline]))
            lineStart = pending.index(after: newline)
            searchFrom = lineStart
        }
        pending.removeSubrange(pending.startIndex..<lineStart)
        return lines
    }
}
