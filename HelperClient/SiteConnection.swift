import Foundation

/// The one way to the site: a request sent and its answer read, on a URLSession of its own (cookies in memory, taken
/// from every host the flow crosses, nothing cached), ended with it. Nothing is sent, a redirect's target included, to
/// an address the site's rule refuses. A transport error and a status of 400 or more come back as a SiteFailure, an
/// answer as text. Each hop is logged at info by its method and host, with its status or its failure, and each redirect
/// with its target's host and whether it was followed: never a path or a query, which may carry the session, nor a form.
final class SiteConnection {
    /// An answer: where it came from, after any redirect, the request that got it (its method and host, as the hop's
    /// line names it), its status, and its body decoded, with the charset it was decoded in.
    struct Answer {
        let url: URL
        let hop: String
        let status: Int
        let text: String
        let encoding: String.Encoding
    }

    /// The most of a body read, 8 MB: about thirty times the largest page the site serves (a month's timecard, 277 KB,
    /// saved), which grows by rows, not by orders. A body past it is not held whole, copied or parsed.
    static let bodyCap = 8 * 1024 * 1024

    /// What Safari sends with each request, asking for pages in English: the session-expired dialog is read in English.
    private static let browserHeaders = [
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
            + "Version/18.1 Safari/605.1.15",
        "Accept-Language": "en-US,en;q=0.9",
    ]

    /// The bytes a browser sends of a form's names and values as they are; a space is sent as `+`, any other as %XX.
    private static let sentAsIs = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789*-._".utf8)

    private let site: SiteAddresses
    private let session: URLSession
    private let log: @Sendable (HelperLogLevel, String) -> Void

    /// - Parameters:
    ///   - bound: each request's longest run, its redirects included.
    ///   - log: the driver's, for each hop's line.
    init(site: SiteAddresses, bound: TimeInterval, log: @escaping @Sendable (HelperLogLevel, String) -> Void) {
        self.site = site
        self.log = log
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .always
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = bound
        session = URLSession(configuration: configuration)
    }

    deinit {
        session.invalidateAndCancel()
    }

    /// Gets the address; from a page, as a browser follows a link on it, naming the page.
    func get(_ url: URL, from page: URL? = nil, headers: [String: String] = [:]) async throws -> Answer {
        var request = URLRequest(url: url)
        request.setValue(page?.absoluteString, forHTTPHeaderField: "Referer")
        return try await send(request, headers: headers)
    }

    /// Posts the fields form-encoded, as a browser posts a form from a page: naming the page and its origin. Not
    /// following redirects, it takes one for an answer of a shape not known.
    func post(
        _ fields: [FormField], to url: URL, from page: URL, headers: [String: String] = [:], followingRedirects: Bool = true
    ) async throws -> Answer {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(fields.map { "\(Self.encoded($0.name))=\(Self.encoded($0.value))" }.joined(separator: "&").utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.origin(of: page), forHTTPHeaderField: "Origin")
        request.setValue(page.absoluteString, forHTTPHeaderField: "Referer")
        return try await send(request, headers: headers, followingRedirects: followingRedirects)
    }

    private func send(_ request: URLRequest, headers: [String: String], followingRedirects: Bool = true) async throws -> Answer {
        guard let url = request.url, site.allows(url) else { throw SiteFailure.insecureURL }
        // The queue cancels a command's Task at its deadline, and nothing more may be sent for it: whether URLSession
        // refuses to start a request on a cancelled Task is not documented.
        if Task.isCancelled { throw SiteFailure.unreachable(neverLeft: true) }
        var request = request
        for (name, value) in Self.browserHeaders.merging(headers, uniquingKeysWith: { $1 }) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let redirects = RedirectGuard(site: site, follows: followingRedirects, sending: request, log: log)
        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: redirects)
        } catch {
            let failure = Self.failure(for: error)
            log(.info, "\(redirects.hopInFlight): \(failure)")
            throw failure
        }
        // The answer is the redirect refused, which its guard logged.
        if redirects.refusedOne { throw followingRedirects ? SiteFailure.insecureURL : SiteFailure.unexpectedAnswer }
        guard let answer = response as? HTTPURLResponse else { throw SiteFailure.unexpectedAnswer }
        let hop = redirects.hopInFlight
        log(.info, "\(hop): \(answer.statusCode)")
        try Self.check(answer.statusCode)
        let (text, encoding) = try await decodedBody(of: bytes, answering: hop, charset: answer.textEncodingName)
        return Answer(url: answer.url ?? url, hop: hop, status: answer.statusCode, text: text, encoding: encoding)
    }

    /// The body as text in the charset the answer names. One past the cap, or not text in that charset, is not read,
    /// and a line says which and its size: nothing of it reaches the page's line or the kept file.
    private func decodedBody(
        of bytes: URLSession.AsyncBytes, answering hop: String, charset: String?
    ) async throws -> (String, String.Encoding) {
        guard let body = try await Self.body(of: bytes) else {
            log(.info, "\(hop): the answer runs past \(Self.bodyCap) bytes, so it is not read")
            throw SiteFailure.unexpectedAnswer
        }
        let encoding = Self.encoding(named: charset)
        guard let text = String(data: body, encoding: encoding) else {
            let named = charset ?? "utf-8"
            log(.info, "\(hop): the answer's \(body.count) bytes are not text in \(named), so it is not read")
            throw SiteFailure.unexpectedAnswer
        }
        return (text, encoding)
    }

    /// The body as it comes, up to the cap: nil past it, the rest never read.
    private static func body(of bytes: URLSession.AsyncBytes) async throws -> Data? {
        var body = Data()
        do {
            for try await byte in bytes {
                guard body.count < bodyCap else { return nil }
                body.append(byte)
            }
        } catch {
            throw failure(for: error)
        }
        return body
    }

    /// A transport error as a failure: a timeout, or no answer, which never left only when the request provably wasn't
    /// sent (no host, no connection, offline, a TLS failure). In doubt, it may have left.
    static func failure(for error: Error) -> SiteFailure {
        guard let error = error as? URLError else { return .unreachable(neverLeft: false) }
        switch error.code {
        case .timedOut:
            return .timedOut
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet, .secureConnectionFailed,
             .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid, .clientCertificateRejected, .clientCertificateRequired:
            return .unreachable(neverLeft: true)
        default:
            return .unreachable(neverLeft: false)
        }
    }

    /// 404 and 410 are not found (the address is wrong or gone), 500 and up the site failing, any other status of 400
    /// or more the site refusing the request.
    private static func check(_ status: Int) throws {
        guard status >= 400 else { return }
        if status == 404 || status == 410 { throw SiteFailure.notFound }
        if status >= 500 { throw SiteFailure.serverError }
        throw SiteFailure.requestRefused(status: status)
    }

    /// The charset the answer names, utf-8 when it names none or one the platform doesn't know.
    private static func encoding(named name: String?) -> String.Encoding {
        guard let name = name else { return .utf8 }
        let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard encoding != kCFStringEncodingInvalidId else { return .utf8 }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
    }

    /// scheme://host[:port], as a browser names a page's origin.
    private static func origin(of page: URL) -> String {
        let port = page.port.map { ":\($0)" } ?? ""
        return "\(page.scheme ?? "")://\(page.host ?? "")\(port)"
    }

    private static func encoded(_ text: String) -> String {
        text.utf8.map { byte in
            if sentAsIs.contains(byte) { return String(UnicodeScalar(byte)) }
            return byte == UInt8(ascii: " ") ? "+" : String(format: "%%%02X", byte)
        }.joined()
    }
}

/// Follows a redirect only for a request that follows any, and only to an address the site's rule allows: a 307
/// carries the request on, the password or the punch with it. Logs each redirect, and keeps the hop in flight for the
/// connection's line on its answer: a redirect followed is a request of its own, maybe by another method.
private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    private let site: SiteAddresses
    private let follows: Bool
    private let log: @Sendable (HelperLogLevel, String) -> Void
    private let lock = NSLock()
    private var refused = false
    private var hop: String

    init(
        site: SiteAddresses, follows: Bool, sending request: URLRequest,
        log: @escaping @Sendable (HelperLogLevel, String) -> Void
    ) {
        self.site = site
        self.follows = follows
        self.log = log
        hop = request.hopName
    }

    /// Whether it refused one, its request's answer then being the redirect itself.
    var refusedOne: Bool {
        lock.lock()
        defer { lock.unlock() }
        return refused
    }

    /// The request in flight, as the log names it: the one sent, or the redirect followed last.
    var hopInFlight: String {
        lock.lock()
        defer { lock.unlock() }
        return hop
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let redirect = "\(hopInFlight): \(response.statusCode), to \(request.url?.host ?? "no host")"
        if let refusal = refusal(of: request) {
            lock.lock()
            refused = true
            lock.unlock()
            log(.info, "\(redirect), refused: \(refusal)")
            completionHandler(nil)
            return
        }
        lock.lock()
        hop = request.hopName
        lock.unlock()
        log(.info, "\(redirect), followed")
        completionHandler(request)
    }

    /// Why the redirect is not followed, as the log says it; nil when it is.
    private func refusal(of redirect: URLRequest) -> String? {
        guard follows else { return "this request follows no redirect" }
        guard let target = redirect.url, site.allows(target) else { return SiteFailure.insecureURL.description }
        return nil
    }
}

private extension URLRequest {
    /// Its method and its address's host: nothing of a path or a query, which may carry the session.
    var hopName: String {
        "\(httpMethod ?? "GET") \(url?.host ?? "no host")"
    }
}
