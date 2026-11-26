import Foundation

/// A served page as a browser reads it: its elements and their text, the forms it would submit, and where its links
/// point. It knows nothing of any site. The parse behind it, Foundation's XML document from tidied HTML, stays in this
/// file.
struct HTMLPage {
    /// Where the page was served from: its links and form actions are resolved against it.
    let url: URL
    private let root: HTMLElement?

    /// Markup that can't be read at all reads as a page with nothing on it, which no caller takes for a page it knows.
    init(html: String, url: URL) {
        self.url = url
        let document = try? XMLDocument(xmlString: html, options: [.documentTidyHTML])
        root = document?.rootElement().map { HTMLElement(node: $0) }
    }

    /// Every element carrying the class, in document order.
    func elements(withClass name: String) -> [HTMLElement] {
        everyElement.filter { $0.hasClass(name) }
    }

    /// Every form whose action can be read, in document order.
    var forms: [HTMLForm] {
        everyElement.filter { $0.tag == "form" }.compactMap { HTMLForm($0, page: url) }
    }

    /// Where each link points, resolved against the page's address; a link whose address can't be read is left out.
    var links: [URL] {
        everyElement.filter { $0.tag == "a" }.compactMap { anchor in
            anchor.attribute("href").flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
        }
    }

    /// The page's meta refresh as HTML reads its content: the whole seconds the browser waits (a fraction dropped),
    /// then, after `;`, `,` or a space, the address it goes to, maybe after `URL=` and maybe in quotes, resolved against
    /// the page's; the page's own when the content names none. Nil when the page has none, or its content can't be read
    /// as one.
    var refresh: (seconds: Int, address: URL)? {
        let meta = everyElement.first { $0.tag == "meta" && $0.attribute("http-equiv")?.lowercased() == "refresh" }
        guard let content = meta?.attribute("content"),
              let delay = content.range(of: #"^\s*[0-9]+"#, options: .regularExpression),
              let seconds = Int(content[delay].trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let named = content[delay.upperBound...].replacingOccurrences(
            of: #"^[0-9.]*[\s;,]*(url\s*=\s*)?["']?|["'].*"#, with: "",
            options: [.regularExpression, .caseInsensitive]
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !named.isEmpty else { return (seconds, url) }
        guard let address = URL(string: named, relativeTo: url) else { return nil }
        return (seconds, address.absoluteURL)
    }

    /// Every element, in document order: none when the markup couldn't be read.
    var everyElement: [HTMLElement] {
        guard let root = root else { return [] }
        return [root] + root.allDescendants
    }
}

/// One element of a page.
struct HTMLElement {
    fileprivate let node: XMLElement

    /// Its tag name, lowercased.
    var tag: String {
        (node.localName ?? node.name ?? "").lowercased()
    }

    /// Its text as a reader sees it: each run of white space one space, none at either end.
    var text: String {
        (node.stringValue ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    func attribute(_ name: String) -> String? {
        node.attribute(forName: name)?.stringValue
    }

    func hasClass(_ name: String) -> Bool {
        attribute("class")?.split(whereSeparator: \.isWhitespace).contains { $0 == name } ?? false
    }

    /// The elements inside it with this tag name, in document order.
    func descendants(_ tag: String) -> [HTMLElement] {
        allDescendants.filter { $0.tag == tag }
    }

    fileprivate var allDescendants: [HTMLElement] {
        var found: [HTMLElement] = []
        func walk(_ parent: XMLNode) {
            for case let child as XMLElement in parent.children ?? [] {
                found.append(HTMLElement(node: child))
                walk(child)
            }
        }
        walk(node)
        return found
    }

    fileprivate func isSame(as other: HTMLElement) -> Bool {
        node === other.node
    }
}

/// A name and a value, as a form sends them.
struct FormField: Equatable {
    let name: String
    let value: String
}

/// A form, and what a browser sends when it is submitted.
struct HTMLForm {
    /// Its action resolved against the page's address, which it is when the form names none.
    let action: URL
    /// POST when the form says so, else GET.
    let method: String
    private let controls: [HTMLElement]

    private static let controlTags: Set<String> = ["input", "button", "select", "textarea"]

    fileprivate init?(_ form: HTMLElement, page: URL) {
        let named = form.attribute("action") ?? ""
        guard let action = named.isEmpty ? page : URL(string: named, relativeTo: page)?.absoluteURL else { return nil }
        self.action = action
        method = form.attribute("method")?.lowercased() == "post" ? "POST" : "GET"
        controls = form.allDescendants.filter { HTMLForm.controlTags.contains($0.tag) }
    }

    func hasControl(named name: String) -> Bool {
        controls.contains { $0.attribute("name") == name }
    }

    /// What a browser sends when the first submit button of this name submits the form, after the values given were
    /// typed into the fields of those names: every named control in the form's order but the disabled, the unchecked
    /// boxes and every other button.
    func submission(by submitter: String, typing typed: [String: String] = [:]) -> [FormField] {
        let pressed = controls.first { HTMLForm.isSubmitButton($0) && $0.attribute("name") == submitter }
        return controls.flatMap { control -> [FormField] in
            guard let name = control.attribute("name"), !name.isEmpty, control.attribute("disabled") == nil else {
                return []
            }
            if HTMLForm.isButton(control) {
                let isPressed = pressed.map { control.isSame(as: $0) } ?? false
                return isPressed ? [FormField(name: name, value: control.attribute("value") ?? "")] : []
            }
            return HTMLForm.values(of: control, typed: typed[name]).map { FormField(name: name, value: $0) }
        }
    }

    private static func isButton(_ control: HTMLElement) -> Bool {
        let type = control.attribute("type")?.lowercased()
        if control.tag == "button" { return true }
        return control.tag == "input" && ["submit", "image", "reset", "button"].contains(type)
    }

    /// A button without a type is a submit button.
    private static func isSubmitButton(_ control: HTMLElement) -> Bool {
        let type = control.attribute("type")?.lowercased()
        if control.tag == "button" { return type != "reset" && type != "button" }
        return control.tag == "input" && type == "submit"
    }

    /// The values a control that isn't a button sends: none for an unchecked box, each chosen option of a list.
    private static func values(of control: HTMLElement, typed: String?) -> [String] {
        switch control.tag {
        case "select":
            return chosenOptions(of: control).map { $0.attribute("value") ?? $0.text }
        case "textarea":
            return [typed ?? control.node.stringValue ?? ""]
        default:
            let type = control.attribute("type")?.lowercased()
            if type == "checkbox" || type == "radio" {
                return control.attribute("checked") == nil ? [] : [control.attribute("value") ?? "on"]
            }
            return [typed ?? control.attribute("value") ?? ""]
        }
    }

    /// A list sends each option marked chosen, or, choosing one, the last marked, else its first.
    private static func chosenOptions(of select: HTMLElement) -> [HTMLElement] {
        let options = select.descendants("option").filter { $0.attribute("disabled") == nil }
        let marked = options.filter { $0.attribute("selected") != nil }
        if select.attribute("multiple") != nil { return marked }
        return (marked.last ?? options.first).map { [$0] } ?? []
    }
}
