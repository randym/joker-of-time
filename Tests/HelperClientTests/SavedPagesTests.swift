import XCTest
@testable import HelperClient

/// The real site's pages as saved (mock-site/reference/, the user's own and git-ignored), read through AdminPage:
/// whether the tidied parse keeps what the driver reads in a page as it was saved (a browser's save, which may differ
/// from what the site serves), scripts and all, with no doctype, and whether the site's names the driver reads it by are
/// the page's. The made-up pages of the other tests
/// are written to suit the reader; these are not. Counts and names only: no value of the pages' is read into a test.
/// On a checkout without them, each test skips.
final class SavedPagesTests: XCTestCase {
    private static let reference = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("mock-site/reference")

    /// The timecard: every row of the month with its date, the menu's link to the timecard, and the form that turns
    /// to the previous period, sent as its button sends it.
    func testTheTimecardIsReadWithItsRowsLinkAndPreviousPeriod() throws {
        let page = try savedPage("kot-timecard-full.html")
        guard case .timecard(let rows) = page.kind else { return XCTFail("not read as the timecard") }
        let sent = try XCTUnwrap(page.previousPeriod).fields.map(\.name)

        XCTAssertTrue((28...31).contains(rows.count), "\(rows.count) rows")
        XCTAssertTrue(rows.allSatisfy { $0.date.range(of: #"^\d{2}/\d{2}"#, options: .regularExpression) != nil })
        XCTAssertTrue(try XCTUnwrap(page.timecardLink).path.hasPrefix("/admin/"))
        XCTAssertEqual(sent.filter { $0 == "before_month" }.count, 1)
        XCTAssertEqual(sent.filter { $0 == "year" }.count, 2)
        XCTAssertEqual(sent.filter { $0 == "month" }.count, 2)
        XCTAssertTrue(sent.contains("page_id"))
        XCTAssertTrue(sent.contains("show_record_address_flag"), "the checked box")
        XCTAssertFalse(sent.contains("holiday_detail_type"), "the unchecked box")
        XCTAssertFalse(sent.contains("next_month"), "another button")
        XCTAssertFalse(sent.contains("action_id"), "another button")
    }

    /// Both saved sign-in pages are read as the sign-in form, sent with its fields to an address on the site.
    func testTheSignInFormIsReadWithItsFields() throws {
        for name in ["kot-timecard-login.html", "kot-login-bad-for-direct-timecard-access.html"] {
            guard case .signInForm(let form) = try savedPage(name).kind else { XCTFail(name); continue }
            let sent = form.fields(login: "typed-id", password: "typed-password")

            XCTAssertEqual(form.action.scheme, "https", name)
            XCTAssertEqual(form.action.path, "/admin", name)
            XCTAssertEqual(
                sent.map(\.name), ["login_id", "login_password", "page_id", "page_id", "action_id", "call_from"], name
            )
            XCTAssertEqual(sent.first { $0.name == "login_id" }?.value, "typed-id", name)
            XCTAssertEqual(sent.first { $0.name == "login_password" }?.value, "typed-password", name)
        }
    }

    /// The session-expired page is read as the session's end.
    func testTheSessionExpiredPageIsRead() throws {
        guard case .sessionExpired = try savedPage("kot-timecard-session-expired.html").kind else {
            return XCTFail("not read as the session's end")
        }
    }

    private func savedPage(_ name: String) throws -> AdminPage {
        let file = SavedPagesTests.reference.appendingPathComponent(name)
        guard let data = FileManager.default.contents(atPath: file.path) else {
            throw XCTSkip("\(name) is not in mock-site/reference/: the saved pages are the user's own, not the repo's")
        }
        let html = try XCTUnwrap(String(data: data, encoding: .utf8), "\(name) is not utf-8")
        return AdminPage(HTMLPage(html: html, url: URL(string: "https://s3.ta.kingoftime.jp/admin")!))
    }
}
