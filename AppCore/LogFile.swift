import Foundation

/// A log written from any thread: each line whole, to stderr and to the end of the file, in the order written. The file
/// and its folder are made when missing: at the first line, or after someone deleted them.
public final class LogFile: Sendable {
    private static let timestamps: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private let url: URL
    /// Every write goes through it: two lines written at once would otherwise both land at the same end, one over the
    /// other, or the first line's making of the file would replace one another thread had just made.
    private let queue = DispatchQueue(label: "AppCore.LogFile")

    public init(url: URL) {
        self.url = url
    }

    /// Writes the line to stderr, and to the file after the time it was logged. It returns once both are written, so a
    /// line logged just before a quit is not lost.
    public func write(_ line: String, loggedAt date: Date) {
        let stamped = Data("\(Self.timestamps.string(from: date)) \(line)\n".utf8)
        queue.sync {
            fputs(line + "\n", stderr)
            append(stamped)
        }
    }

    private func append(_ data: Data) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard FileManager.default.fileExists(atPath: url.path) else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
}
