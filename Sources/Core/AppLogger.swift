import Foundation
import AppCore

/// Logging to stderr and ~/Library/Application Support/JokerOfTime/[env].log, from any thread. Gated by
/// AppSettings.logLevel.
enum AppLogger {
    private static let file = LogFile(
        url: URL.applicationSupportDirectory
            .appendingPathComponent("JokerOfTime", isDirectory: true)
            .appendingPathComponent("\(AppEnvironment.current).log")
    )

    private static func log(_ message: String, level: LogLevel, tag: String) {
        let minLevel = AppSettings.shared.logLevel
        guard minLevel != .none, minLevel >= level else { return }
        file.write("[\(tag)] \(message)", loggedAt: Date())
    }

    static func error(_ message: String) {
        log(message, level: .debug, tag: "ERROR")
    }

    static func debug(_ message: String) {
        log(message, level: .debug, tag: "DEBUG")
    }

    static func info(_ message: String) {
        log(message, level: .info, tag: "INFO")
    }

    static func verbose(_ message: String) {
        log(message, level: .verbose, tag: "VERBOSE")
    }
}
