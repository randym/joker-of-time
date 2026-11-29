import XCTest
@testable import HelperClient

/// The generic reader on made-up pages: forms, links and text as a browser reads them.
final class HTMLPageTests: XCTestCase {
    private let served = URL(string: "https://site.example/admin/session-segment?page_id=top")!

    /// A form is sent as a browser sends it: every named field in the form's order, typed values in place, the pressed
    /// button and no other, checked boxes only, the chosen option, nothing disabled. The sign-in posts every field the
    /// served form carries, a token the site checks included: one missing, and every sync is refused.
    func testAFormIsSentAsABrowserSendsIt() throws {
        let page = HTMLPage(html: """
            <html><head><title>a form</title></head><body>
            <form name="FormName" method="post" action="/admin">
              <input type="text" name="login_id">
              <input type="password" name="login_password" value="">
              <input type="hidden" name="page_id" value="/login/login_form">
              <input type="hidden" name="page_id" value="/login/login_form">
              <input type="checkbox" name="remember" value="1" checked>
              <input type="checkbox" name="unchecked" value="1">
              <input type="radio" name="choice" value="a">
              <input type="radio" name="choice" value="b" checked>
              <select name="list"><option value="x">X</option><option value="y" selected>Y</option></select>
              <input type="text" name="off" value="1" disabled>
              <input type="text" value="no name">
              <input type="submit" name="action_id" value="1" style="display: none">
              <input type="submit" name="other" value="2">
              <button type="button" name="plain">plain</button>
              <button name="untyped" value="3">a button with no type submits</button>
              <input type="hidden" name="call_from" value="login_form">
            </form>
            </body></html>
            """, url: served)
        let form = try XCTUnwrap(page.forms.first)

        let sent = form.submission(by: "action_id", typing: ["login_id": "employee", "login_password": "p@ss w&rd"])
        XCTAssertEqual(sent.map { "\($0.name)=\($0.value)" }, [
            "login_id=employee", "login_password=p@ss w&rd", "page_id=/login/login_form", "page_id=/login/login_form",
            "remember=1", "choice=b", "list=y", "action_id=1", "call_from=login_form",
        ])
        let byUntyped = form.submission(by: "untyped").map(\.name)
        XCTAssertTrue(byUntyped.contains("untyped"))
        XCTAssertFalse(byUntyped.contains("action_id"))
        XCTAssertEqual(form.method, "POST")
    }

    /// Links and form actions are resolved against the address the page was served from: the session is carried in
    /// the URLs the site serves, so one resolved against any other address would leave it behind.
    func testLinksAndActionsAreResolvedAgainstTheServedPage() throws {
        let page = HTMLPage(html: """
            <html><head><title>links</title></head><body>
            <a href="/admin/next-segment?page_id=/working/monthly_individual_working_list&amp;Ab3dE6gH=0123456789abcdef">t</a>
            <a href="relative?x=1">r</a>
            <a href="https://elsewhere.example/page">e</a>
            <a name="no-address">n</a>
            <form method="post" action=""><input type="submit" name="s" value="1"></form>
            <form action="relative/path"><input type="submit" name="s" value="1"></form>
            </body></html>
            """, url: served)

        XCTAssertEqual(page.links.map(\.absoluteString), [
            "https://site.example/admin/next-segment?page_id=/working/monthly_individual_working_list&Ab3dE6gH=0123456789abcdef",
            "https://site.example/admin/relative?x=1",
            "https://elsewhere.example/page",
        ])
        XCTAssertEqual(page.forms.map(\.action.absoluteString), [
            served.absoluteString, "https://site.example/admin/relative/path",
        ])
        XCTAssertEqual(page.forms.map(\.method), ["POST", "GET"])
    }

    /// Japanese text is kept as served: 平日 is what makes today a working day, and a page that declares no charset is
    /// read the same, since the reader is given text, not bytes.
    func testJapaneseTextIsKept() {
        let page = HTMLPage(html: """
            <html><head><title>rows</title></head><body><table><tbody><tr>
            <td class="day"><p>11/24（月）</p></td><td class="type"><p>平日</p></td>
            </tr></tbody></table></body></html>
            """, url: served)

        XCTAssertEqual(page.elements(withClass: "day").map(\.text), ["11/24（月）"])
        XCTAssertEqual(page.elements(withClass: "type").map(\.text), ["平日"])
    }
}
