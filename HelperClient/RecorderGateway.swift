import Foundation

/// The recorder's gateway, spoken as the recorder's own script speaks it (mock-site/reference/js/main.min.js): the
/// sign-in, the check that starts each command, and the punch. It holds the account the sign-in gave (user_data), in
/// memory only, replaced by each check, on a connection of its own that ends with it.
final class RecorderGateway {
    /// The script's version, whose fields and answers these are. A constant, not read from the live script: a newer
    /// number sent with these fields would claim a protocol this doesn't speak.
    static let version = "1.4.23"

    enum Punch {
        case clockIn
        case clockOut

        /// The mark of the button the recorder draws for it (main.min.js:2837-2856).
        var mark: String {
            switch self {
            case .clockIn: return "1"
            case .clockOut: return "2"
            }
        }
    }

    /// Sign-in codes the script names as refusing the account: unusable, locked, address not allowed, ID or password
    /// wrong, before hiring, after leaving (main.min.js:153-204).
    private static let refusedCodes: Set<String> = [
        "002", "003", "004", "005", "006", "007", "008", "009", "010", "011", "012", "101", "102", "110",
    ]
    /// Sign-in codes asking for a two-step code.
    private static let twoStepCodes: Set<String> = ["112", "113"]
    /// The code the gateway answers when the site itself is failing.
    private static let siteFailingCode = "998"
    /// What jQuery sends with the script's requests, besides the page's address and origin.
    private static let headers = ["X-Requested-With": "XMLHttpRequest", "Accept": "application/json, text/javascript, */*; q=0.01"]

    private let site: SiteAddresses
    private let connection: SiteConnection
    private var account: RecorderAccount?

    /// - Parameter log: the driver's, for each hop's line.
    init(site: SiteAddresses, bound: TimeInterval, log: @escaping @Sendable (HelperLogLevel, String) -> Void) {
        self.site = site
        connection = SiteConnection(site: site, bound: bound, log: log)
    }

    func signIn(with credentials: HelperCredentials) async throws {
        let answer = try await post([
            FormField(name: "page_id", value: "account_verify"),
            FormField(name: "account", value: credentials.login),
            FormField(name: "password", value: credentials.password),
        ])
        account = try Self.account(signedInBy: answer)
    }

    /// The check the recorder runs of a stored sign-in; its OK refreshes the account.
    func check() async throws {
        guard let account = account else { throw SiteFailure.signedOut }
        let answer = try await post([
            FormField(name: "token", value: account.tokenA),
            FormField(name: "user_token", value: account.userToken),
            FormField(name: "timerecorder_id", value: account.selectedRecorder),
        ])
        self.account = try Self.account(checkedBy: answer)
    }

    /// The punch's fields, made without sending anything: a recorder that asks of a punch what the app can't give is
    /// refused here.
    func prepare(_ punch: Punch, browserID: String, at now: Date) throws -> [FormField] {
        guard let account = account else { throw SiteFailure.signedOut }
        return try Self.fields(of: punch, account: account, browserID: browserID, at: now)
    }

    /// Sends a prepared punch, following no redirect: a 307 would carry the punch on, and a punch is never sent twice.
    /// From its send on, only the gateway's OK says it landed.
    func send(punch fields: [FormField]) async throws {
        let answer = try await post(fields, followingRedirects: false)
        switch text(answer["result"]) {
        case "OK": return
        case "NG": throw SiteFailure.serverError
        default: throw SiteFailure.unexpectedAnswer
        }
    }

    /// A sign-in's answer as the script reads it (main.min.js:4578-4615): OK with the account signs in; NG asks for a
    /// two-step code, refuses the account, or, with any other code, is the site failing; anything else, NONE included,
    /// is not known.
    static func account(signedInBy answer: [String: Any]) throws -> RecorderAccount {
        guard text(answer["result"]) == "NG" else { return try account(in: answer) }
        let code = text(answer["code"]) ?? ""
        if twoStepCodes.contains(code) { throw SiteFailure.twoStepAsked }
        if refusedCodes.contains(code) { throw SiteFailure.signInRefused }
        throw SiteFailure.serverError
    }

    /// A check's answer as the script reads it (main.min.js:4890-4920): OK refreshes the account; NG asks for a
    /// sign-in, or is the site failing.
    static func account(checkedBy answer: [String: Any]) throws -> RecorderAccount {
        guard text(answer["result"]) == "NG" else { return try account(in: answer) }
        throw text(answer["code"]) == siteFailingCode ? SiteFailure.serverError : SiteFailure.signedOut
    }

    /// The fields the script sends for a click with no location fix and no photo (main.min.js:805-853, 5184-5285),
    /// before the version and the time it adds to every request.
    static func fields(of punch: Punch, account: RecorderAccount, browserID: String, at now: Date) throws -> [FormField] {
        guard account.takesAPunchByClick, let button = account.buttonID(marked: punch.mark) else {
            throw SiteFailure.unsupportedRecorder
        }
        guard let time = account.recorderTime(at: now) else { throw SiteFailure.unexpectedAnswer }
        return [
            ("id", button), ("latitude", ""), ("longitude", ""), ("highAcPos", ""), ("lowAcPos", ""),
            ("highAccuracyFlg", "false"), ("credential_code", "40"), ("record_image", ""),
            ("user_token", account.userToken), ("timerecorder_id", account.selectedRecorder), ("browser_id", browserID),
            ("unique_timestamp", time), ("token", account.tokenB),
        ].map { FormField(name: $0.0, value: $0.1) }
    }

    private static func account(in answer: [String: Any]) throws -> RecorderAccount {
        guard text(answer["result"]) == "OK", let fields = answer["user_data"] as? [String: Any] else {
            throw SiteFailure.unexpectedAnswer
        }
        return RecorderAccount(fields)
    }

    /// Posts the fields with the version and the time in milliseconds, as the script's every request carries them
    /// (main.min.js:1082-1155), and reads the JSON object it answers.
    private func post(_ fields: [FormField], followingRedirects: Bool = true) async throws -> [String: Any] {
        let sent = fields + [
            FormField(name: "version", value: Self.version),
            FormField(name: "d_param", value: String(Int64(Date().timeIntervalSince1970 * 1000))),
        ]
        let answer = try await connection.post(
            sent, to: site.gateway, from: site.recorder, headers: Self.headers, followingRedirects: followingRedirects
        )
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: Data(answer.text.utf8))
        } catch {
            throw SiteFailure.unexpectedAnswer
        }
        guard let object = parsed as? [String: Any] else { throw SiteFailure.unexpectedAnswer }
        return object
    }
}

/// The account as the recorder's sign-in and checks give it (user_data), read as loosely as the script reads it:
/// each field a string or a number, a missing one sent empty.
struct RecorderAccount {
    private let fields: [String: Any]

    init(_ fields: [String: Any]) {
        self.fields = fields
    }

    var tokenA: String { text(token["token_a"]) ?? "" }
    var tokenB: String { text(token["token_b"]) ?? "" }
    var userToken: String { text((fields["user"] as? [String: Any])?["user_token"]) ?? "" }

    /// No password, no photo and no location asked of a punch (main.min.js:5141-5156, 5203-5228): the app gives none.
    var takesAPunchByClick: Bool {
        let locationRequired = flag("use_gps_flag") && flag("no_gps_no_record")
        return !flag("need_password") && !flag("use_camera_on_record_flag") && !locationRequired
    }

    /// The first of the recorder's buttons drawn with the mark, as the page draws them in order.
    func buttonID(marked mark: String) -> String? {
        let buttons = recorder["record_button"] as? [[String: Any]] ?? []
        return buttons.first { text($0["mark"]) == mark }.flatMap { text($0["id"]) }
    }

    /// What the page's list of recorders holds (main.min.js:5753-5781, 2817-2829): sorted by section code, the last
    /// marked selected, else the first; empty when the account has none, as the page sends its hidden list.
    var selectedRecorder: String {
        let listed = (fields["timerecorders"] as? [[String: Any]] ?? []).enumerated()
            .sorted { RecorderAccount.listedBefore($0, $1) }
            .map(\.element)
        let chosen = listed.last { isTruthy($0["isSelected"]) } ?? listed.first
        return chosen.flatMap { text($0["timerecorderId"]) } ?? ""
    }

    /// The recorder's clock as its script keeps it (main.min.js:3343-3375): UTC moved by the account's offset in
    /// milliseconds, written as wall time; the Mac's own time when the offset is 'not use'. Nil when the offset is
    /// missing or not a number, where the script would take none: the punch would carry UTC's wall time, nine hours
    /// early in Japan, and a punch at the wrong time is past the commit point.
    func recorderTime(at now: Date) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyyMMddHHmmss"
        let offset = text(recorder["time_zone_offset"])
        if offset == "not use" {
            formatter.timeZone = .current
            return formatter.string(from: now)
        }
        guard let milliseconds = offset.flatMap({ Double($0) }), milliseconds.isFinite else { return nil }
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter.string(from: now.addingTimeInterval(milliseconds / 1000))
    }

    /// By section code, numbers by their value and anything else by its text; equals in the list's own order, as the
    /// page's sort keeps them.
    private static func listedBefore(
        _ first: (offset: Int, element: [String: Any]), _ second: (offset: Int, element: [String: Any])
    ) -> Bool {
        let (one, other) = (first.element["sectionCode"], second.element["sectionCode"])
        if let one = one as? NSNumber, let other = other as? NSNumber, one != other {
            return one.doubleValue < other.doubleValue
        }
        let (oneText, otherText) = (text(one) ?? "", text(other) ?? "")
        return oneText == otherText ? first.offset < second.offset : oneText < otherText
    }

    private var token: [String: Any] { fields["token"] as? [String: Any] ?? [:] }
    private var recorder: [String: Any] { fields["timerecorder"] as? [String: Any] ?? [:] }

    private func flag(_ name: String) -> Bool {
        text(recorder[name]) == "1"
    }
}

/// A JSON value as the script compares or sends it: a string as it is, a number as its digits.
private func text(_ value: Any?) -> String? {
    switch value {
    case let string as String: return string
    case let number as NSNumber: return number.stringValue
    default: return nil
    }
}

/// Whether the page's script would take the value as true: a true, a number not zero, a string not empty.
private func isTruthy(_ value: Any?) -> Bool {
    switch value {
    case let string as String: return !string.isEmpty
    case let number as NSNumber: return number.doubleValue != 0
    default: return false
    }
}
