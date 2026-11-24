import Foundation

/// One session with the site, and the queue's one way to it: signed out when made, signed in by an authenticate
/// request, and dropped by the queue at a stop or a deadline, a new one taking the next request.
///
/// The queue calls one `answer` at a time on a driver, so a driver's own state needs no lock. A driver starts no Task of
/// its own, detached or not: everything it sends is awaited in the Task the queue holds, so the queue's cancel stops the
/// request in flight, and nothing is sent after it.
protocol SiteDriver: AnyObject {
    /// Carries out the request and says how it went. The credentials are kept no longer than the call.
    func answer(_ request: HelperRequestName, with credentials: HelperCredentials) async -> HelperAnswer
}
