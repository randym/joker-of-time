import Foundation
import AppCore

/// The network and the site as the app last learned them, on main, and the readiness the menu shows from them and the
/// stored credentials' facts.
@MainActor
final class PreflightState: ObservableObject {
    static let shared = PreflightState()

    /// Connected until NetworkMonitor says otherwise: its first path update says so when the Mac starts offline.
    @Published private(set) var networkConnected: Bool = true
    /// Set only from a command's end: unreachable when its notice is CannotReachSite, reachable when it read the
    /// timecard.
    @Published private(set) var siteReachable: Bool = true

    private init() {}

    func setNetworkConnected(_ connected: Bool) {
        networkConnected = connected
    }

    func setSiteReachable(_ reachable: Bool) {
        siteReachable = reachable
    }

    /// A screenshot takes the network and the site as available: the menu it publishes shows the app ready, whatever
    /// the network of the Mac that captured it.
    var readiness: Readiness {
        let credentials = CredentialsManager.shared
        return Readiness(
            networkConnected: networkConnected || ScreenshotMode.isOn,
            credentialsStored: credentials.hasStoredCredentials,
            keychainFailed: credentials.keychainErrorMessage != nil,
            siteReachable: siteReachable || ScreenshotMode.isOn
        )
    }
}

extension NotReadyReason {
    var reasonKey: String {
        switch self {
        case .failedCheck(.offline): return "preflight.network_offline"
        case .failedCheck(.keychainFailed): return "preflight.keychain_error"
        case .failedCheck(.credentialsRequired): return "preflight.credentials_required"
        case .siteUnreachable: return "preflight.cannot_reach_site"
        }
    }

    var iconName: String {
        switch self {
        case .failedCheck(.offline): return "wifi.exclamationmark.circle"
        case .failedCheck(.keychainFailed): return "person.crop.circle.badge.exclamationmark"
        case .failedCheck(.credentialsRequired): return "person.crop.circle.badge.plus"
        case .siteUnreachable: return "mappin.slash.circle"
        }
    }
}
