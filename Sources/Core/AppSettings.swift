import Foundation
import AppCore

/// Log level for AppLogger. When level is N, messages at N and "lower" verbosity are emitted (e.g. at info we emit error, debug, info).
enum LogLevel: String, CaseIterable, Comparable, Identifiable {
    case none
    case debug
    case info
    case verbose

    var id: String { rawValue }

    var ordinal: Int {
        switch self {
        case .none: return 0
        case .debug: return 1
        case .info: return 2
        case .verbose: return 3
        }
    }

    static func < (lhs: LogLevel, rhs: LogLevel) -> Bool {
        lhs.ordinal < rhs.ordinal
    }
}

/// User-configurable settings for JokerOfTime.
/// Production and dev settings are stored separately to prevent dev-only settings from leaking into production builds.
/// - Production settings: workdayHours, runOnLogin, language (available in all builds)
/// - Dev settings: logLevel (dev builds only)
/// Production builds only read/write production settings. Dev builds read/write both.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var workdayHours: Double
    @Published var runOnLogin: Bool
    /// Read once, by L10n at its first string: a change takes effect at the next launch.
    @Published var language: LanguageChoice
    /// The most verbose level AppLogger writes, in LogLevel's order: info in production, which stores no level; verbose
    /// by default in local. AppLogger reads it from any thread, so it is held under a lock; Settings sets it on main.
    var logLevel: LogLevel {
        get {
            logLevelLock.lock()
            defer { logLevelLock.unlock() }
            return storedLogLevel
        }
        set {
            objectWillChange.send()
            logLevelLock.lock()
            storedLogLevel = newValue
            logLevelLock.unlock()
        }
    }

    private let logLevelLock = NSLock()
    /// Read and written under logLevelLock only.
    private var storedLogLevel: LogLevel

    private static let defaultsKeyProduction = "JokerOfTimeSettings"
    private static let defaultsKeyDev = "JokerOfTimeSettings.Dev"
    
    private static let defaultWorkdayHours: Double = 9
    private static let defaultRunOnLogin: Bool = true
    private static let defaultLanguage: LanguageChoice = .followSystem
    private static let defaultLogLevelDev: LogLevel = .verbose
    private static let defaultLogLevelProd: LogLevel = .info

    private init() {
        let defaults = UserDefaults.standard
        
        let prodStored = defaults.dictionary(forKey: Self.defaultsKeyProduction)

        workdayHours = prodStored?["workdayHours"] as? Double ?? Self.defaultWorkdayHours
        runOnLogin = prodStored?["runOnLogin"] as? Bool ?? Self.defaultRunOnLogin
        language = (prodStored?["language"] as? String).flatMap(LanguageChoice.init) ?? Self.defaultLanguage
        
        storedLogLevel = Self.defaultLogLevelProd
        
        guard AppEnvironment.isLocal else { return }
        
        let devStored = defaults.dictionary(forKey: Self.defaultsKeyDev)

        storedLogLevel = (devStored?["logLevel"] as? String).flatMap(LogLevel.init) ?? storedLogLevel
    }

    func save() {
        let defaults = UserDefaults.standard
        
        let prodPayload: [String: Any] = [
            "workdayHours": workdayHours,
            "runOnLogin": runOnLogin,
            "language": language.rawValue
        ]
        defaults.set(prodPayload, forKey: Self.defaultsKeyProduction)
        
        guard AppEnvironment.isLocal else { return }
        
        let devPayload: [String: Any] = [
            "logLevel": logLevel.rawValue
        ]
        defaults.set(devPayload, forKey: Self.defaultsKeyDev)
    }


    /// Convenience for time-based calculations.
    var workDuration: TimeInterval {
        max(0, workdayHours) * 60 * 60
    }
}

