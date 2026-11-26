import XCTest
@testable import HelperClient

/// Which page the admin side served, told apart by the site's names,
/// on made-up pages in the saved pages' structure.
final class AdminPageTests: XCTestCase {
    static let link = "/admin/0123456789abcdef0123456789abcdef?page_id=/working/monthly_individual_working_list&amp;Ab3dE6gH=0123456789abcdef"
    static let menu = #"<table class="htBlock-header_menuBody_inner"><tr><td><a href="\#(link)">タイムカード</a></td></tr></table>"#
    static let previousPeriodForm = """
        <form name="myForm" method="post" action="/admin/0123456789abcdef0123456789abcdef">
        <input type="hidden" name="year" value="2026"><input type="hidden" name="month" value="11">
        <input type="submit" name="before_month" value="前月" style="display: none">
        <input type="submit" name="next_month" value="翌月" style="display: none">
        <input type="hidden" name="page_id" value="/working/monthly_individual_working_list"></form>
        """
    static let table = """
        <div class="htBlock-adjastableTableF"><div class="htBlock-adjastableTableF_inner"><table><tbody>
        <tr><td class="htBlock-scrollTable_day" data-ht-sort-index="WORK_DAY"><p>11/23（日）</p></td>
        <td class="work_day_type" data-ht-sort-index="WORK_DAY_TYPE"><p>法定休日</p></td>
        <td data-ht-sort-index="START_TIMERECORD"><p></p></td><td data-ht-sort-index="END_TIMERECORD"><p></p></td></tr>
        <tr><td class="htBlock-scrollTable_day" data-ht-sort-index="WORK_DAY"><p>11/24（月）</p></td>
        <td class="work_day_type" data-ht-sort-index="WORK_DAY_TYPE"><p>平日</p></td>
        <td data-ht-sort-index="START_TIMERECORD"><p><span class="specific-normal_record_sign">C</span> 09:00<br></p></td>
        <td data-ht-sort-index="END_TIMERECORD"><p></p></td></tr>
        </tbody></table></div></div>
        """
    static func dialog(_ message: String) -> String {
        #"<div class="htBlock-dialog"><div class="htBlock-dialog_message htBlock-info"><div>\#(message)</div></div></div>"#
    }

    /// Each page the driver meets is told apart: the sign-in form (only one that posts), the session-expired page, the
    /// timecard with its rows and previous-period form, and any other page. Each hop's outcome
    /// turns on it: a sign-in form taken for another page would post the password where nothing reads it.
    func testEachPageIsToldApartByTheSitesNames() throws {
        let signIn = page(#"<form method="post" action="https://login.example/admin"><input type="text" name="login_id"><input type="password" name="login_password"><input type="submit" name="action_id" value="1"></form>"#)
        let signInByGet = page(#"<form action="https://login.example/admin"><input type="text" name="login_id"><input type="password" name="login_password"></form>"#)
        let timecard = page(Self.menu + Self.previousPeriodForm + Self.table)

        guard case .signInForm(let form) = signIn.kind else { return XCTFail("the sign-in form") }
        XCTAssertEqual(form.action.absoluteString, "https://login.example/admin")
        guard case .other = signInByGet.kind else { return XCTFail("a form that would put the password in an address") }
        guard case .sessionExpired = page(Self.dialog("Your session has expired. Please sign in again.")).kind else {
            return XCTFail("the session-expired page")
        }
        guard case .timecard(let rows) = timecard.kind else { return XCTFail("the timecard") }
        XCTAssertEqual(rows, [
            TimecardRow(date: "11/23（日）", dayType: "法定休日", start: "", end: ""),
            TimecardRow(date: "11/24（月）", dayType: "平日", start: "C 09:00", end: ""),
        ])
        XCTAssertEqual(timecard.previousPeriod?.fields.map(\.name), ["year", "month", "before_month", "page_id"])
    }

    /// A page with the timecard's table is the timecard, whatever is over it, the session-expired dialog included:
    /// nothing else on the page gates its rows. Read as the session's end, the timecard the sign-in lands on would end
    /// the sync unknown.
    func testTheTimecardsTableIsReadWhateverIsOverIt() {
        let expiredOverTheTable = page(Self.dialog("Your session has expired. Please sign in again.") + Self.table)
        guard case .timecard = expiredOverTheTable.kind else { return XCTFail("the session-expired dialog over the table") }
    }

    /// The session-expired page is known by the class the site gives its body, its message in any language: the site
    /// may not answer in the English asked for, and the page read as any other ends the command unknown where
    /// a sign-in is asked for.
    func testTheSessionExpiredPageIsKnownByItsPageClassInAnyLanguage() {
        let message = Self.dialog("セッションの有効期限が切れました。もう一度ログインしてください。")
        guard case .sessionExpired = page(#"<div class="htBlock-body specific-other_8">\#(message)</div>"#).kind else {
            return XCTFail("the session-expired page in Japanese")
        }
    }

    /// The line logged for each page names its structure and none of its values but a page_id: the log is the user's to
    /// share, and the session's id or the pair would sign anyone in as them, the employee's name or id would name them,
    /// and a page's title may hold both. The session's id is known by where it is, after /admin/, whatever its shape,
    /// and the pair's key by its shape, in any case.
    func testThePagesStructureLineHoldsNoSessionPairOrEmployeeID() {
        let form = """
            <form name="myForm" method="post" action="/admin/aB3-dE_9fG2hJ4kL5mN">
            <input type="hidden" name="employee_id" value="E-1029">
            <input type="hidden" name="Ab3dE6gH" value="0123456789abcdef">
            <input type="hidden" name="page_id" value="/working/monthly_individual_working_list"></form>
            """
        let served = html(Self.menu + form + Self.table, title: "タイムカード 山田花子 (E-1029)")
        let line = AdminPageShape(served, kind: AdminPage(served).kind, bytes: 4096).description

        let values = [
            "0123456789abcdef", "fedcba9876543210fedcba9876543210", "aB3-dE_9fG2hJ4kL5mN", "Ab3dE6gH", "E-1029",
            "山田花子",
        ]
        for value in values {
            XCTAssertFalse(line.contains(value), line)
        }
    }

    private func page(_ body: String) -> AdminPage {
        AdminPage(html(body))
    }

    private func html(_ body: String, title: String = "made up") -> HTMLPage {
        let html = #"<html><head><meta charset="utf-8"><title>\#(title)</title></head><body>\#(body)</body></html>"#
        return HTMLPage(html: html, url: URL(string: "https://s3.example/admin/fedcba9876543210fedcba9876543210")!)
    }
}
