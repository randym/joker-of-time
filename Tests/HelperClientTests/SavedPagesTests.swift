import XCTest
@testable import HelperClient

/// The real site's pages as saved (mock-site/reference/, the user's own and git-ignored), read through HTMLPage: whether
/// the tidied parse keeps what the driver reads in a page as the site serves it, scripts and all, with no doctype. The
/// made-up pages of the other tests are written to suit the reader; these are not. Counts and names only: no value of
/// the pages' is read into a test. On a checkout without them, each test skips.
final class SavedPagesTests: XCTestCase {
    private static let reference = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("mock-site/reference")

    /// Every row of the month keeps its date, its day's type and its two punches.
    func testTheTimecardKeepsEveryRowWithItsFourCells() throws {
        let page = try savedPage("kot-timecard-full.html")
        let rows = page.elements(withClass: "htBlock-adjastableTableF")
            .flatMap { $0.descendants("tbody") }
            .flatMap { $0.descendants("tr") }

        XCTAssertTrue((28...31).contains(rows.count), "\(rows.count) rows")
        for row in rows {
            let sortIndexes = row.descendants("td").compactMap { $0.attribute("data-ht-sort-index") }
            for cell in ["WORK_DAY", "WORK_DAY_TYPE", "START_TIMERECORD", "END_TIMERECORD"] {
                XCTAssertEqual(sortIndexes.filter { $0 == cell }.count, 1, cell)
            }
            let date = row.descendants("td").first { $0.attribute("data-ht-sort-index") == "WORK_DAY" }
            XCTAssertNotNil(date?.text.range(of: #"^\d{2}/\d{2}"#, options: .regularExpression), "a date cell")
        }
    }

    /// The menu's link to the timecard and the form that turns to the previous period are both read.
    func testTheTimecardsMenuLinkAndPreviousPeriodFormAreRead() throws {
        let page = try savedPage("kot-timecard-full.html")
        let timecardLinks = page.links.filter { link in
            let query = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return query.contains { $0.name == "page_id" && $0.value == "/working/monthly_individual_working_list" }
        }
        XCTAssertEqual(timecardLinks.count, 1)
        XCTAssertTrue(timecardLinks.first?.path.hasPrefix("/admin/") ?? false)

        let form = try XCTUnwrap(page.forms.first { $0.hasControl(named: "before_month") })
        let names = form.submission(by: "before_month").map(\.name)
        XCTAssertEqual(form.method, "POST")
        XCTAssertTrue(form.action.path.hasPrefix("/admin/"))
        XCTAssertEqual(names.filter { $0 == "before_month" }.count, 1)
        XCTAssertEqual(names.filter { $0 == "year" }.count, 2)
        XCTAssertEqual(names.filter { $0 == "month" }.count, 2)
        XCTAssertTrue(names.contains("page_id"))
        XCTAssertTrue(names.contains("show_record_address_flag"), "the checked box")
        XCTAssertFalse(names.contains("holiday_detail_type"), "the unchecked box")
        XCTAssertFalse(names.contains("next_month"), "another button")
        XCTAssertFalse(names.contains("action_id"), "another button")
    }

    /// Both saved sign-in pages hold the form with its fields, posted to an address on the site.
    func testTheSignInFormIsReadWithItsFields() throws {
        for name in ["kot-timecard-login.html", "kot-login-bad-for-direct-timecard-access.html"] {
            let page = try savedPage(name)
            let forms = page.forms.filter { $0.hasControl(named: "login_id") && $0.hasControl(named: "login_password") }
            XCTAssertEqual(forms.count, 1, name)
            guard let form = forms.first else { continue }
            let sent = form.submission(by: "action_id", typing: ["login_id": "typed-id", "login_password": "typed-password"])

            XCTAssertEqual(form.method, "POST", name)
            XCTAssertEqual(form.action.scheme, "https", name)
            XCTAssertEqual(form.action.path, "/admin", name)
            XCTAssertEqual(
                sent.map(\.name), ["login_id", "login_password", "page_id", "page_id", "action_id", "call_from"], name
            )
            XCTAssertEqual(sent.first { $0.name == "login_id" }?.value, "typed-id", name)
            XCTAssertEqual(sent.first { $0.name == "login_password" }?.value, "typed-password", name)
        }
    }

    /// The session-expired page's dialog is read with its message.
    func testTheSessionExpiredDialogIsRead() throws {
        let page = try savedPage("kot-timecard-session-expired.html")
        let messages = page.elements(withClass: "htBlock-dialog_message").map(\.text)

        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages.first?.contains("Your session has expired") ?? false)
    }

    private func savedPage(_ name: String) throws -> HTMLPage {
        let file = SavedPagesTests.reference.appendingPathComponent(name)
        guard let data = FileManager.default.contents(atPath: file.path) else {
            throw XCTSkip("\(name) is not in mock-site/reference/: the saved pages are the user's own, not the repo's")
        }
        let html = try XCTUnwrap(String(data: data, encoding: .utf8), "\(name) is not utf-8")
        return HTMLPage(html: html, url: URL(string: "https://s3.ta.kingoftime.jp/admin")!)
    }
}
