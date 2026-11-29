import Foundation

/// A page the admin side served, told apart by the site's own names, with what the driver sends from it and where it
/// leads on to by itself. The names are the site's, as its saved pages show them (mock-site/reference/).
struct AdminPage {
    enum Kind {
        /// A page that shows the timecard's table, and its rows, whatever else is on it.
        case timecard([TimecardRow])
        /// The session-expired dialog, on a page with no timecard table.
        case sessionExpired
        case signInForm(SignInForm)
        /// Any other page.
        case other
    }

    let kind: Kind
    /// The timecard's own form as its button that turns to the previous period sends it.
    let previousPeriod: FormPost?
    /// Where a page of no kind known sends the browser on at once, by a meta refresh of 0 seconds: a step, not a page,
    /// which the driver follows as a browser does. A refresh after a wait shows its page to be read first (a notice, a
    /// session's timeout), and one on a page known changes nothing of what that page is.
    let leadsOnTo: URL?

    private static let dialogMessageClass = "htBlock-dialog_message"
    /// The site shows other dialogs: only this message is the session's end.
    private static let sessionExpiredMessage = "Your session has expired"
    /// The class the site gives the session-expired page's body (the sign-in pages' is specific-other_7, the
    /// timecard's specific-other_9): a dialog on it is the session's end, in whatever language the site answered.
    private static let sessionExpiredPageClass = "specific-other_8"
    private static let tableContainerClasses = ["htBlock-adjastableTableF", "htBlock-adjastableTableF_inner"]
    private static let previousPeriodButton = "before_month"

    init(_ page: HTMLPage) {
        kind = Self.kind(of: page)
        previousPeriod = page.forms.first { $0.method == "POST" && $0.hasControl(named: Self.previousPeriodButton) }
            .map { FormPost(action: $0.action, fields: $0.submission(by: Self.previousPeriodButton)) }
        leadsOnTo = Self.address(leadingOnFrom: page, of: kind)
    }

    /// Each mark a page's kind is read by, named, and whether the page has it: the log's line on each page shows them.
    static func marks(on page: HTMLPage) -> [(name: String, found: Bool)] {
        [
            ("timecard table", timecardRows(on: page) != nil),
            ("session-expired dialog", isSessionExpired(page)),
            ("sign-in form", page.forms.contains(where: SignInForm.isOne)),
            ("dialog message", !page.elements(withClass: dialogMessageClass).isEmpty),
        ]
    }

    /// The timecard's table first: a page that shows it is the timecard, and nothing else on it gates its rows (the
    /// user: just get the timecard). Only a page without one is told apart further.
    private static func kind(of page: HTMLPage) -> Kind {
        if let rows = timecardRows(on: page) { return .timecard(rows) }
        if isSessionExpired(page) { return .sessionExpired }
        if let form = page.forms.first(where: SignInForm.isOne) { return .signInForm(SignInForm(form)) }
        return .other
    }

    private static func address(leadingOnFrom page: HTMLPage, of kind: Kind) -> URL? {
        guard case .other = kind, let refresh = page.refresh, refresh.seconds == 0 else { return nil }
        return refresh.address
    }

    /// The session-expired dialog: its message in English, or any dialog on the page the site draws it on.
    private static func isSessionExpired(_ page: HTMLPage) -> Bool {
        let messages = page.elements(withClass: dialogMessageClass).map(\.text)
        guard !messages.isEmpty else { return false }
        if !page.elements(withClass: sessionExpiredPageClass).isEmpty { return true }
        return messages.contains { $0.range(of: sessionExpiredMessage, options: .caseInsensitive) != nil }
    }

    /// Every body row of the tables under the timecard's container, by the first of its two classes the page has;
    /// nil when it has no such table.
    private static func timecardRows(on page: HTMLPage) -> [TimecardRow]? {
        for containerClass in tableContainerClasses {
            let tables = page.elements(withClass: containerClass).flatMap { $0.descendants("table") }
            guard !tables.isEmpty else { continue }
            return tables.flatMap { $0.descendants("tbody") }.flatMap { $0.descendants("tr") }.map { row in
                TimecardRow(
                    date: cell(in: row, sortIndex: "WORK_DAY", orClass: "htBlock-scrollTable_day"),
                    dayType: cell(in: row, sortIndex: "WORK_DAY_TYPE", orClass: "work_day_type"),
                    start: cell(in: row, sortIndex: "START_TIMERECORD"),
                    end: cell(in: row, sortIndex: "END_TIMERECORD")
                )
            }
        }
        return nil
    }

    /// The text of the row's first cell with the sort index or the class, empty when it has none.
    private static func cell(in row: HTMLElement, sortIndex: String, orClass className: String? = nil) -> String {
        let cell = row.descendants("td").first { cell in
            cell.attribute("data-ht-sort-index") == sortIndex || className.map(cell.hasClass) == true
        }
        return cell?.text ?? ""
    }
}

/// The admin side's sign-in form, sent by its hidden submit button, which its visible button clicks.
struct SignInForm {
    private static let loginField = "login_id"
    private static let passwordField = "login_password"
    private static let button = "action_id"

    private let form: HTMLForm

    fileprivate init(_ form: HTMLForm) {
        self.form = form
    }

    /// A form with the account's two fields that posts them: one that would put the password in an address is not
    /// taken for it.
    fileprivate static func isOne(_ form: HTMLForm) -> Bool {
        form.method == "POST" && form.hasControl(named: loginField) && form.hasControl(named: passwordField)
    }

    var action: URL { form.action }

    /// Every field the served form carries, as its button sends it, with the account typed in.
    func fields(login: String, password: String) -> [FormField] {
        form.submission(by: Self.button, typing: [Self.loginField: login, Self.passwordField: password])
    }
}

/// A form as its button sends it: where, and what.
struct FormPost {
    let action: URL
    let fields: [FormField]
}
