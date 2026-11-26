import Foundation

/// The timecard, read on the admin side (requirements 11 to 15): signed in to with the account's credentials, on a
/// connection made for one command, and reached only by what the site serves (its redirects, its links, its forms),
/// never by an address made here: the session may be carried in them. After every hop it asks AdminPage what came.
final class AdminTimecard {
    /// What Safari asks for when it loads a page.
    private static let pageHeaders = ["Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"]

    private let site: SiteAddresses
    private let connection: SiteConnection
    /// The last page read, and where it came from: the next hop follows its link or its form.
    private var last: (url: URL, page: AdminPage)?

    /// A connection of its own, with cookies of its own: one left from an earlier command could turn the sign-in
    /// form's address into a signed-in page.
    /// - Parameter log: the driver's, for each hop's line.
    init(site: SiteAddresses, bound: TimeInterval, log: @escaping @Sendable (HelperLogLevel, String) -> Void) {
        self.site = site
        connection = SiteConnection(site: site, bound: bound, log: log)
    }

    /// Signs in to the admin form with the credentials, and reads the timecard by the menu's link.
    func read(signingInWith credentials: HelperCredentials) async throws -> [TimecardRow] {
        let (form, formPage) = try await signInForm()
        try await signIn(form, from: formPage, with: credentials)
        return try await readByLink()
    }

    /// Reads the timecard by the menu's link on the last page read. Each link carries a random pair of its page's, and
    /// one followed twice may be refused, as the session-expired page's "operation different from the ordinary
    /// routine".
    func readByLink() async throws -> [TimecardRow] {
        guard let last = last, let link = last.page.timecardLink else { throw SiteFailure.unexpectedAnswer }
        let answer = try await connection.get(link, from: last.url, headers: Self.pageHeaders)
        return try Self.rows(on: load(answer))
    }

    /// Reads the previous period by the last page's own form, as its button sends it.
    func readPreviousPeriod() async throws -> [TimecardRow] {
        guard let last = last, let form = last.page.previousPeriod else { throw SiteFailure.unexpectedAnswer }
        let answer = try await connection.post(form.fields, to: form.action, from: last.url, headers: Self.pageHeaders)
        return try Self.rows(on: load(answer))
    }

    /// The admin address, its redirects followed: the sign-in form is expected.
    private func signInForm() async throws -> (SignInForm, URL) {
        let answer = try await connection.get(site.admin, headers: Self.pageHeaders)
        switch load(answer).kind {
        case .signInForm(let form): return (form, answer.url)
        case .sessionExpired: throw SiteFailure.signedOut
        case .timecard, .other: throw SiteFailure.unexpectedAnswer
        }
    }

    /// The form posted as served, by its own button, the account typed in: a signed-in page with the menu's link to
    /// the timecard is expected. The site answers it 307, naming the host that checks the credentials, and it is posted
    /// there again, as a browser follows a 307: the method and the body kept. Whether the real site signs in by that
    /// re-post is not yet checked against it.
    private func signIn(_ form: SignInForm, from page: URL, with credentials: HelperCredentials) async throws {
        let fields = form.fields(login: credentials.login, password: credentials.password)
        let answer = try await connection.post(fields, to: form.action, from: page, headers: Self.pageHeaders)
        let signedIn = load(answer)
        switch signedIn.kind {
        // The form back after our own post is a refusal, whatever it says: one missed would post the password again
        // at every sync, which may lock the account; whether the form does is not checked against the real site.
        case .signInForm: throw SiteFailure.signInRefused
        case .sessionExpired: throw SiteFailure.sessionEndedAfterSignIn
        case .timecard, .other: guard signedIn.timecardLink != nil else { throw SiteFailure.unexpectedAnswer }
        }
    }

    /// A page where the timecard is expected, after the sign-in post: its rows. The sign-in form or the session-expired
    /// page there is the session's end.
    private static func rows(on page: AdminPage) throws -> [TimecardRow] {
        switch page.kind {
        case .timecard(let rows): return rows
        case .signInForm, .sessionExpired: throw SiteFailure.sessionEndedAfterSignIn
        case .other: throw SiteFailure.unexpectedAnswer
        }
    }

    /// The answer read as a page of the admin side, which the next hop leads on from.
    private func load(_ answer: SiteConnection.Answer) -> AdminPage {
        let page = AdminPage(HTMLPage(html: answer.text, url: answer.url))
        last = (answer.url, page)
        return page
    }
}
