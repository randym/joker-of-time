import Foundation

/// Where the last admin answer the driver couldn't read is kept, for the user to look at and to make a test page of:
/// its body as served, in its own charset, under a comment naming its request's method, host and status. Each answer
/// kept replaces the last. Nothing of our request is written: no cookie, header or field. The parts known to carry
/// the session or the account are redacted, and the rest stays as served, so the page parses as it was served: the
/// path segment after an address's leading /admin/, each query value in a quoted address or a meta refresh, each
/// input's value and the content of a meta named for a token or csrf. Patterns over a whole page can't be shown to
/// catch every shape a page writes these in, so the redaction is best effort: the user reads the file before sharing
/// it beyond their Mac.
struct UnrecognisedAnswerFile {
    private static let redaction = "redacted"
    private static let patternOptions: String.CompareOptions = [.regularExpression, .caseInsensitive]
    /// What comes before a query's name: ? or &, or & escaped for HTML, by name or by number with any zeros, or for a
    /// script's string.
    private static let querySeparator = #"(?:&amp;|&#0*38;|&#x0*26;|\\u0026|[?&])"#
    /// A separator and the query's name after it, up to its =.
    private static let nextQueryName = #"\#(querySeparator)[^&#"'\s<>=(){}?]+="#
    /// A query's name and its value, the name kept. The value runs to the next query's name, through any = and any ? or
    /// & that starts none, so nothing of a padded token or a nested query's value is left in clear.
    private static let queryValue = #"(\#(nextQueryName))(?:(?!\#(nextQueryName))[^#"'\s<>(){};])+"#
    /// A quoted string with no whitespace that holds a query's name, an address in an attribute or a script: only
    /// there is a query redacted, so script code, such as `e&&o=i`, stays as served. A query may come without its ?, as
    /// a string of its own after its address's.
    private static let quotedAddress =
        #""[^"\s]*\#(querySeparator)[^"\s=&]+=[^"\s]*"|'[^'\s]*\#(querySeparator)[^'\s=&]+=[^'\s]*'"#
    /// What a tag holds before its end, a quoted value taken whole: a `>` inside quotes doesn't end the tag.
    private static let insideTag = #"(?:[^>"']|"[^"]*"|'[^']*')"#
    /// A meta refresh's tag: the address it sends the browser to follows a space, so no quoted address holds it.
    private static let refreshTag = #"<meta\b(?=\#(insideTag)*\shttp-equiv\s*=\s*["']?refresh\b)\#(insideTag)*>"#
    /// An input, up to its value's first character: any input's, as a page may echo the login it was sent.
    private static let inputUpToItsValue = #"(<input\b\#(insideTag)*?\svalue\s*=\s*"#
    /// A meta whose name holds token or csrf, up to its content's first character.
    private static let tokenMetaUpToItsContent =
        #"(<meta\b(?=\#(insideTag)*\sname\s*=\s*["']?[^"'\s>]*(?:token|csrf))\#(insideTag)*?\scontent\s*=\s*"#
    /// Each input's value and each token meta's content, in double quotes, single quotes or none, its quotes kept.
    private static let attributeValues: [(pattern: String, template: String)] =
        [inputUpToItsValue, tokenMetaUpToItsContent].flatMap { upToTheValue in
            [
                (pattern: upToTheValue + #"")[^"]+""#, template: "$1\(redaction)\""),
                (pattern: upToTheValue + #"')[^']+'"#, template: "$1\(redaction)'"),
                (pattern: upToTheValue + #")[^\s"'>]+"#, template: "$1\(redaction)"),
            ]
        }
    /// The segment after /admin/ where /admin/ begins a path, the session's id: after a host, or after no folder's
    /// name (no letter, digit, _ or escaping \ right before it), in an address or a script's escaped string. Under
    /// another folder, as in /css/admin/, it is no session's.
    private static let sessionSegment =
        #"((?:(?<![\w\\])|(?://|\\/\\/)[a-z0-9.:-]+)(?:/|\\/)admin(?:/|\\/))[^/?#"'\s<>\\&]+"#

    let url: URL

    /// Its path as the log names it, the home folder as ~: the log may be shared, and the home folder's name is the
    /// user's.
    var shownPath: String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }

    /// Writes the answer in its own charset, replacing the one kept before. The folder is made when missing.
    func keep(_ answer: SiteConnection.Answer) throws {
        let page = "<!-- \(answer.hop): \(answer.status) -->\n" + Self.redacted(answer.text)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try page.write(to: url, atomically: true, encoding: answer.encoding)
    }

    /// The text with the path segment after a leading /admin/, the session's id, given as `shown`.
    static func sessionMasked(_ text: String, as shown: String) -> String {
        text.replacingOccurrences(of: sessionSegment, with: "$1\(shown)", options: patternOptions)
    }

    /// The page with each part known to carry the session or the account redacted: the path segment after a leading
    /// /admin/; every query value in a quoted address or a meta refresh's tag, its name kept; and every input's value
    /// and token meta's content, its quotes kept.
    static func redacted(_ html: String) -> String {
        let queriesRedacted = [quotedAddress, refreshTag].reduce(sessionMasked(html, as: redaction)) { page, holder in
            replacingEach(holder, in: page) { queries in
                queries.replacingOccurrences(of: queryValue, with: "$1\(redaction)", options: patternOptions)
            }
        }
        return attributeValues.reduce(queriesRedacted) { page, attributeValue in
            page.replacingOccurrences(
                of: attributeValue.pattern, with: attributeValue.template, options: patternOptions
            )
        }
    }

    /// The text with each part the pattern matches, from the left, given by `replace`; the rest as it is.
    private static func replacingEach(
        _ pattern: String, in text: String, with replace: (Substring) -> String
    ) -> String {
        var replaced = ""
        var unread = text.startIndex
        while let found = text.range(of: pattern, options: patternOptions, range: unread..<text.endIndex) {
            replaced += text[unread..<found.lowerBound]
            replaced += replace(text[found])
            unread = found.upperBound
        }
        return replaced + text[unread...]
    }
}
