import Foundation

/// Why the app is not ready, the first in the checks' order: a check a command runs first, or the site.
public enum NotReadyReason: Equatable {
    case failedCheck(CheckFailure)
    case siteUnreachable
}

/// What the menu shows and allows, from the facts the app holds.
public struct Readiness: Equatable {
    /// Nil when ready.
    public let notReadyReason: NotReadyReason?
    /// Enabled whenever running a sync could clear the state: it reads the keychain again and reaches for the site, but
    /// brings back neither the network nor credentials nobody stored.
    public let syncEnabled: Bool
    /// Clock In and Clock Out, only when ready, as 1.1.0.
    public let punchesEnabled: Bool
    /// Settings, except offline, as 1.1.0.
    public let settingsEnabled: Bool

    public init(networkConnected: Bool, credentialsStored: Bool, keychainFailed: Bool, siteReachable: Bool) {
        let reason: NotReadyReason?
        if !networkConnected {
            reason = .failedCheck(.offline)
        } else if keychainFailed {
            reason = .failedCheck(.keychainFailed)
        } else if !credentialsStored {
            reason = .failedCheck(.credentialsRequired)
        } else if !siteReachable {
            reason = .siteUnreachable
        } else {
            reason = nil
        }
        notReadyReason = reason
        syncEnabled = ![.failedCheck(.offline), .failedCheck(.credentialsRequired)].contains(reason)
        punchesEnabled = reason == nil
        settingsEnabled = reason != .failedCheck(.offline)
    }
}
