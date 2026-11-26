import Foundation

/// The timecard, read on the admin side (requirements 11 to 15): signed in to with the account's credentials, on a
/// connection made for one command, and reached only by what the site serves (its redirects, its refreshes and its
/// forms), never by an address made here: the session may be carried in them. The sign-in lands on the timecard, and a
/// later read asks for the address it landed at. After every hop it asks AdminPage what came and logs the page's
/// structure; a page that ends the command unknown is kept for the user to look at.
final class AdminTimecard {
    /// What Safari asks for when it loads a page.
    private static let pageHeaders = ["Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"]

    private let site: SiteAddresses
    private let connection: SiteConnection
    private let unrecognisedAnswers: UnrecognisedAnswerFile
    private let log: @Sendable (HelperLogLevel, String) -> Void
    /// The last answer read, and its page: the next hop sends its form, and an answer not read is kept from it.
    private var last: (answer: SiteConnection.Answer, page: AdminPage)?
    /// Where the sign-in landed, the timecard, the session and the page in its address: a later read asks for it.
    private var timecardAddress: URL?

    /// A connection of its own, with cookies of its own: one left from an earlier command could turn the sign-in
    /// form's address into a signed-in page.
    /// - Parameters:
    ///   - unrecognisedAnswerFile: where an answer the driver couldn't read is kept.
    ///   - log: the driver's, for each hop's line and each page's.
    init(
        site: SiteAddresses, bound: TimeInterval, unrecognisedAnswerFile: URL,
        log: @escaping @Sendable (HelperLogLevel, String) -> Void
    ) {
        self.site = site
        connection = SiteConnection(site: site, bound: bound, log: log)
        unrecognisedAnswers = UnrecognisedAnswerFile(url: unrecognisedAnswerFile)
        self.log = log
    }

    /// Signs in to the admin form with the credentials, and reads the timecard the sign-in lands on.
    func read(signingInWith credentials: HelperCredentials) async throws -> [TimecardRow] {
        let (form, formPage) = try await signInForm()
        return try await signIn(form, from: formPage, with: credentials)
    }

    /// Reads the timecard again at the address the sign-in landed at, the site's own.
    func readAgain() async throws -> [TimecardRow] {
        guard let last = last, let address = timecardAddress else { throw keptAsNotRead(.unexpectedAnswer) }
        let answer = try await connection.get(address, from: last.answer.url, headers: Self.pageHeaders)
        return try await rows(on: arrival(from: load(answer), of: answer).page)
    }

    /// Reads the previous period by the last page's own form, as its button sends it.
    func readPreviousPeriod() async throws -> [TimecardRow] {
        guard let last = last, let form = last.page.previousPeriod else { throw keptAsNotRead(.unexpectedAnswer) }
        let answer = try await connection.post(
            form.fields, to: form.action, from: last.answer.url, headers: Self.pageHeaders
        )
        return try await rows(on: arrival(from: load(answer), of: answer).page)
    }

    /// Keeps the last answer read, as one the driver couldn't read, and logs where. A write that fails is logged, and
    /// the command ends as it would have: its end is the site's answer, not the file's.
    func keepLastAnswer() {
        guard let answer = last?.answer else { return }
        do {
            try unrecognisedAnswers.keep(answer)
            log(.info, "the admin answer not read is kept in \(unrecognisedAnswers.shownPath)")
        } catch {
            let failure = error as NSError
            log(.info, "the admin answer not read could not be kept: \(failure.domain) \(failure.code)")
        }
    }

    /// The admin address, its redirects followed: the sign-in form is expected.
    private func signInForm() async throws -> (SignInForm, URL) {
        let answer = try await connection.get(site.admin, headers: Self.pageHeaders)
        switch load(answer).kind {
        case .signInForm(let form): return (form, answer.url)
        case .sessionExpired: throw SiteFailure.signedOut
        case .timecard, .other: throw keptAsNotRead(.unexpectedAnswer)
        }
    }

    /// The form posted as served, by its own button, the account typed in: the timecard is expected. The site answers
    /// it 307, naming the host that checks the credentials and the timecard's address there, and it is posted there
    /// again, as a browser follows a 307: the method and the body kept. The real site answers that with a page that
    /// leads on at once to the timecard.
    private func signIn(
        _ form: SignInForm, from page: URL, with credentials: HelperCredentials
    ) async throws -> [TimecardRow] {
        let fields = form.fields(login: credentials.login, password: credentials.password)
        let posted = try await connection.post(fields, to: form.action, from: page, headers: Self.pageHeaders)
        let answered = load(posted)
        // Only the form back in answer to our own post is a refusal, whatever it says: one missed would post the
        // password again at every sync, which may lock the account; whether the form does is not checked against the
        // real site. The form where its refresh leads comes after the post was taken: the session's end, not a refusal.
        if case .signInForm = answered.kind { throw SiteFailure.signInRefused }
        let (answer, landing) = try await arrival(from: answered, of: posted)
        let timecardRows = try rows(on: landing)
        timecardAddress = answer.url
        return timecardRows
    }

    /// A page where the timecard is expected after the sign-in: its rows. The sign-in form or the session-expired page
    /// there is the session's end.
    private func rows(on page: AdminPage) throws -> [TimecardRow] {
        switch page.kind {
        case .timecard(let rows): return rows
        case .signInForm, .sessionExpired: throw keptAsNotRead(.sessionEndedAfterSignIn)
        case .other: throw keptAsNotRead(.unexpectedAnswer)
        }
    }

    /// The page an answer brings where the timecard is expected, given the answer's own: that page or, when it only
    /// leads on at once (AdminPage.leadsOnTo), the page at that address, got as a browser follows it, from the
    /// answer's. One a hop, on the redirect's rule: a page that leads on again, or to an address of no site configured,
    /// is the page it is, of no kind known, and its hop ends on it.
    private func arrival(
        from page: AdminPage, of answer: SiteConnection.Answer
    ) async throws -> (answer: SiteConnection.Answer, page: AdminPage) {
        guard let next = page.leadsOnTo, site.allows(next) else { return (answer, page) }
        let landed = try await connection.get(next, from: answer.url, headers: Self.pageHeaders)
        return (landed, load(landed))
    }

    /// The failure of a step that ends the command unknown, the last answer kept: what the site served there is the
    /// only record of why.
    private func keptAsNotRead(_ failure: SiteFailure) -> SiteFailure {
        keepLastAnswer()
        return failure
    }

    /// The answer read as a page of the admin side, which the next hop leads on from, its structure logged.
    private func load(_ answer: SiteConnection.Answer) -> AdminPage {
        let html = HTMLPage(html: answer.text, url: answer.url)
        let page = AdminPage(html)
        let shape = AdminPageShape(html, kind: page.kind, bytes: answer.text.utf8.count)
        log(.info, "admin page from \(answer.url.host ?? "no host"): \(shape)")
        last = (answer, page)
        return page
    }
}
