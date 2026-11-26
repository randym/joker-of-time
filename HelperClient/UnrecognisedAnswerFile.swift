import Foundation

/// Where the last admin answer the driver couldn't read is kept, for the user to look at and to make a test page of:
/// its body as served, in its own charset, under a comment naming its request's method, host and status. Every part
/// that carries the session is redacted, and the rest stays as served, so the page parses as it was served. Each
/// answer kept replaces the last. Nothing of our request is written: no cookie, header or field.
struct UnrecognisedAnswerFile {
    private static let redaction = "redacted"
    private static let patternOptions: String.CompareOptions = [.regularExpression, .caseInsensitive]
    /// A query's name and its value, the name kept.
    private static let queryValue = #"([?&][^&#"'\s<>=(){}?]+=)[^&#"'\s<>=(){};]+"#
    /// A quoted string with no whitespace that holds a query's name, an address in an attribute or a script: only
    /// there is a query redacted, so script code, such as `e&&o=i`, stays as served. A query may come without its ?, as
    /// a string of its own after its address's.
    private static let quotedAddress = #""[^"\s]*[?&][^"\s=&]+=[^"\s]*"|'[^'\s]*[?&][^'\s=&]+=[^'\s]*'"#
    /// What a tag holds before its end, a quoted value taken whole: a `>` inside quotes doesn't end the tag.
    private static let insideTag = #"(?:[^>"']|"[^"]*"|'[^']*')"#
    /// A hidden input, up to its value's first character.
    private static let hiddenInputUpToItsValue =
        #"(<input\b(?=\#(insideTag)*\stype\s*=\s*["']?hidden\b)\#(insideTag)*?\svalue\s*=\s*"#
    /// A hidden input's value in double quotes, in single quotes or in none, its quotes kept.
    private static let hiddenValues: [(pattern: String, template: String)] = [
        (hiddenInputUpToItsValue + #"")[^"]+""#, "$1\(redaction)\""),
        (hiddenInputUpToItsValue + #"')[^']+'"#, "$1\(redaction)'"),
        (hiddenInputUpToItsValue + #")[^\s"'>]+"#, "$1\(redaction)"),
    ]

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

    /// The text with the path segment after /admin/, the session's id, given as `shown`: in an address, or in a
    /// script's escaped string.
    static func sessionMasked(_ text: String, as shown: String) -> String {
        text.replacingOccurrences(
            of: #"((?:/|\\/)admin(?:/|\\/))[^/?#"'\s<>\\&]+"#, with: "$1\(shown)", options: patternOptions
        )
    }

    /// The page with each part that carries the session redacted: the path segment after /admin/; every query value
    /// in an address, its name kept; and every hidden input's value, its quotes kept.
    static func redacted(_ html: String) -> String {
        let addressesRedacted = replacingEach(quotedAddress, in: sessionMasked(html, as: redaction)) { address in
            address.replacingOccurrences(of: queryValue, with: "$1\(redaction)", options: patternOptions)
        }
        return hiddenValues.reduce(addressesRedacted) { page, hiddenValue in
            page.replacingOccurrences(of: hiddenValue.pattern, with: hiddenValue.template, options: patternOptions)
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
