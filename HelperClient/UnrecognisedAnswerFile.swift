import Foundation

/// Where the last admin answer the driver couldn't read is kept, for the user to look at and to make a test page of:
/// its body as served, under a comment naming its request's method, host and status. Every part that carries the
/// session is redacted, and the rest stays byte for byte, so the page parses as it was served. Each answer kept
/// replaces the last. Nothing of our request is written: no cookie, header or field.
struct UnrecognisedAnswerFile {
    private static let redaction = "redacted"
    /// What a tag holds before its end, a quoted value taken whole: a `>` inside quotes doesn't end the tag.
    private static let insideTag = #"(?:[^>"']|"[^"]*"|'[^']*')"#
    /// A hidden input, up to its value's first character.
    private static let hiddenInputUpToItsValue =
        #"(<input\b(?=\#(insideTag)*\stype\s*=\s*["']?hidden\b)\#(insideTag)*?\svalue\s*=\s*"#

    let url: URL

    /// Its path as the log names it, the home folder as ~: the log may be shared, and the home folder's name is the
    /// user's.
    var shownPath: String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    /// Writes the answer, replacing the one kept before. The folder is made when missing.
    func keep(_ answer: SiteConnection.Answer) throws {
        let page = "<!-- \(answer.hop): \(answer.status) -->\n" + Self.redacted(answer.text)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(page.utf8).write(to: url, options: .atomic)
    }

    /// The page with each part that carries the session redacted: the path segment after /admin/, in an address or in
    /// a script's escaped string; every query value wherever an address is written (an href, an action, a src, a
    /// script's string), its name kept; and every hidden input's value, its quotes kept.
    static func redacted(_ html: String) -> String {
        let replacements: [(pattern: String, template: String)] = [
            (#"((?:/|\\/)admin(?:/|\\/))[^/?#"'\s<>\\&]+"#, "$1\(redaction)"),
            (#"([?&][^&#"'\s<>=(){}?]+=)[^&#"'\s<>=(){};]+"#, "$1\(redaction)"),
            (hiddenInputUpToItsValue + #"")[^"]+""#, "$1\(redaction)\""),
            (hiddenInputUpToItsValue + #"')[^']+'"#, "$1\(redaction)'"),
            (hiddenInputUpToItsValue + #")[^\s"'>]+"#, "$1\(redaction)"),
        ]
        return replacements.reduce(html) { page, replacement in
            page.replacingOccurrences(
                of: replacement.pattern, with: replacement.template, options: [.regularExpression, .caseInsensitive]
            )
        }
    }
}
