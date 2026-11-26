import Foundation

/// One line of an admin page's structure, logged for each page read, so a production run names a page the driver
/// didn't know without the session or the account's values. It gives whether the markup parsed and its size, the
/// page's own names (title, language, body class), what AdminPage made of it and each mark it reads it by, the forms by
/// their names and controls, the links' page ids, and whether a script or a refresh moves the browser on by itself. The
/// one value shown is a page_id, the site's name for a page. A path shows a session's id as <id>, a pair's key shows as
/// <pair>, and no script's text is given: the timecard's scripts carry the company's code and the employee's id.
struct AdminPageShape: CustomStringConvertible {
    let description: String

    /// A path segment of this many letters and digits or more is a session's id.
    private static let sessionIDLength = 16
    private static let titleLength = 80
    private static let controlTags = ["input", "button", "select", "textarea"]

    init(_ page: HTMLPage, kind: AdminPage.Kind, bytes: Int) {
        let elements = page.everyElement
        func first(_ tag: String) -> HTMLElement? { elements.first { $0.tag == tag } }
        let title = first("title").map { String($0.text.prefix(Self.titleLength)) } ?? ""
        let language = first("html")?.attribute("lang") ?? "none"
        let bodyClass = first("body")?.attribute("class") ?? ""
        let marks = AdminPage.marks(on: page).map { "\($0.name) \(Self.yesOrNo($0.found))" }
        let refreshes = elements.contains(where: Self.isRefresh)
        let parts: [String] = [
            "parsed \(Self.yesOrNo(!elements.isEmpty)), \(elements.count) elements, \(bytes) bytes",
            "title \"\(title)\"",
            "lang \(language)",
            "body class \"\(bodyClass)\"",
            "kind \(Self.name(of: kind))",
            "marks: \(marks.joined(separator: ", "))",
            Self.forms(in: elements, on: page.url),
            Self.links(page.links),
            Self.scripts(in: elements),
            "meta refresh \(Self.yesOrNo(refreshes))",
        ]
        description = parts.joined(separator: "; ")
    }

    private static func name(of kind: AdminPage.Kind) -> String {
        switch kind {
        case .timecard(let rows): return "timecard, \(rows.count) rows"
        case .sessionExpired: return "session expired"
        case .signInForm: return "sign-in form"
        case .other: return "other"
        }
    }

    /// Each form by its name or id, its method, its action's path, and its controls' names, a page_id with its value.
    private static func forms(in elements: [HTMLElement], on page: URL) -> String {
        let forms = elements.filter { $0.tag == "form" }.map { form -> String in
            let name = form.attribute("name") ?? form.attribute("id") ?? "unnamed"
            let method = form.attribute("method")?.uppercased() == "POST" ? "POST" : "GET"
            let action = form.attribute("action").flatMap { URL(string: $0, relativeTo: page) }?.path ?? page.path
            let controls = controlTags.flatMap(form.descendants).compactMap(control)
            return "[\(name), \(method), \(masked(action)), controls \(controls.joined(separator: " "))]"
        }
        return "forms \(forms.count): \(forms.joined(separator: " "))"
    }

    /// A control's name; a pair's key, eight capitals and digits, as <pair>; a page_id with its value.
    private static func control(_ control: HTMLElement) -> String? {
        guard let name = control.attribute("name"), !name.isEmpty else { return nil }
        if name.range(of: "^[A-Z0-9]{8}$", options: .regularExpression) != nil { return "<pair>" }
        if name == "page_id" { return "page_id(\(control.attribute("value") ?? ""))" }
        return name
    }

    /// The path with each segment long enough to be a session's id shown as <id>.
    private static func masked(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false).map { segment in
            let isSessionID = segment.count >= sessionIDLength
                && segment.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            return isSessionID ? "<id>" : String(segment)
        }.joined(separator: "/")
    }

    /// The links' count, and the page ids they name, each once, sorted.
    private static func links(_ links: [URL]) -> String {
        let pageIDs = Set(links.compactMap { link in
            URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "page_id" }?.value
        })
        return "links \(links.count), page_ids [\(pageIDs.sorted().joined(separator: ", "))]"
    }

    /// The scripts' count, and whether one written on the page submits a form or sets the location.
    private static func scripts(in elements: [HTMLElement]) -> String {
        let scripts = elements.filter { $0.tag == "script" }
        let written = scripts.filter { $0.attribute("src") == nil }.map(\.text)
        let submits = written.contains { $0.contains(".submit(") }
        let setsLocation = written.contains {
            $0.range(of: #"location(\.href)?\s*=[^=]|location\.(replace|assign)\("#, options: .regularExpression) != nil
        }
        return "scripts \(scripts.count) (submit \(yesOrNo(submits)), location \(yesOrNo(setsLocation)))"
    }

    private static func isRefresh(_ element: HTMLElement) -> Bool {
        element.tag == "meta" && element.attribute("http-equiv")?.lowercased() == "refresh"
    }

    private static func yesOrNo(_ flag: Bool) -> String {
        flag ? "yes" : "no"
    }
}
