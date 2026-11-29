import Foundation
import Network

/// Observes network path and posts a notification when connectivity changes. Use for preflight and graceful handling (e.g. show "Offline", retry when back online).
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    /// Notification when path status changes. userInfo["isConnected"] = Bool. Posted on main queue.
    static let connectivityDidChangeNotification = Notification.Name("NetworkConnectivityDidChange")

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "io.github.randym.JokerOfTime.network")

    /// Whether the last path seen was satisfied: read and written only on the monitor's queue. Main hears each change
    /// as the value it changed to, in the notification.
    private var isConnected: Bool = true

    private init() {
        monitor = NWPathMonitor()
    }

    /// Start observing. Call once at launch (e.g. from AppDelegate).
    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            self?.pathChanged(connected: path.status == .satisfied)
        }
        monitor.start(queue: queue)
    }

    private func pathChanged(connected: Bool) {
        guard connected != isConnected else { return }
        isConnected = connected
        DispatchQueue.main.async {
            AppLogger.info("Network: \(connected ? "connected" : "offline")")
            NotificationCenter.default.post(
                name: Self.connectivityDidChangeNotification, object: nil, userInfo: ["isConnected": connected]
            )
        }
    }
}
