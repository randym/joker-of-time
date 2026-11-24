import Foundation

/// A page the admin side served, told apart by the site's own names, with what the driver reads or sends from it. The
/// timecard's names are those stage 1's browser read it by (src/selectors.ts); the others are the saved pages'
/// (mock-site/reference/).
struct AdminPage {
    enum Kind {
        /// The session-expired dialog. It wins over a table drawn beneath it.
        case sessionExpired
        case signInForm(SignInForm)
        /// A page that shows the timecard's table, and its rows.
        case timecard([TimecardRow])
        /// Any other page.
        case other
    }

    let kind: Kind
    /// The menu's link to the timecard.
    let timecardLink: URL?
    /// The timecard's own form as its button that turns to the previous period sends it.
    let previousPeriod: FormPost?

    private static let dialogMessageClass = "htBlock-dialog_message"
    /// The site shows other dialogs over a readable table: only this message is the session's end.
    private static let sessionExpiredMessage = "Your session has expired"
    /// The class the site gives the session-expired page's body (the sign-in pages' is specific-other_7, the
    /// timecard's specific-other_9): a dialog on it is the session's end, in whatever language the site answered.
    private static let sessionExpiredPageClass = "specific-other_8"
    private static let tableContainerClasses = ["htBlock-adjastableTableF", "htBlock-adjastableTableF_inner"]
    private static let timecardPageID = "/working/monthly_individual_working_list"
    private static let previousPeriodButton = "before_month"

    init(_ page: HTMLPage) {
        kind = Self.kind(of: page)
        timecardLink = page.links.first { link in
            let query = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return query.contains { $0.name == "page_id" && $0.value == Self.timecardPageID }
        }
        previousPeriod = page.forms.first { $0.method == "POST" && $0.hasControl(named: Self.previousPeriodButton) }
            .map { FormPost(action: $0.action, fields: $0.submission(by: Self.previousPeriodButton)) }
    }

    private static func kind(of page: HTMLPage) -> Kind {
        if isSessionExpired(page) { return .sessionExpired }
        if let form = page.forms.first(where: SignInForm.isOne) { return .signInForm(SignInForm(form)) }
        if let rows = timecardRows(on: page) { return .timecard(rows) }
        return .other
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
