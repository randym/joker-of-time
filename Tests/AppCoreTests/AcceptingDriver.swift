import Foundation
@testable import HelperClient

/// Takes every request, answering ok, and records its name.
final class AcceptingDriver: SiteDriver {
    private let lock = NSLock()
    private var names: [String] = []

    var namesSent: [String] {
        lock.lock()
        defer { lock.unlock() }
        return names
    }

    func answer(_ request: DriverRequest, with credentials: HelperCredentials) async -> DriverAnswer {
        record(request.name)
        return .ok(nil)
    }

    private func record(_ name: String) {
        lock.lock()
        defer { lock.unlock() }
        names.append(name)
    }
}
