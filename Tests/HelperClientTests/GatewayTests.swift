import XCTest
@testable import HelperClient

/// The recorder's gateway as its own script speaks it (requirements 6, 7, 8 and 20), its answers and its punch made
/// without a send.
final class GatewayTests: XCTestCase {
    private static let accountFields = """
        {"token": {"token_a": "token-a", "token_b": "token-b"}, "user": {"user_token": "user-token"},
         "timerecorder": {"time_zone_offset": "32400000", "record_button": [
             {"id": "17", "mark": "2"}, {"id": "9", "mark": 0}, {"id": "16", "mark": "1"}, {"id": "18", "mark": "1"}]},
         "timerecorders": [
             {"timerecorderId": "r-b", "sectionCode": "200", "isSelected": true},
             {"timerecorderId": "r-a", "sectionCode": "100", "isSelected": true},
             {"timerecorderId": "r-c", "sectionCode": "300", "isSelected": false}]}
        """

    /// A sign-in's answers as the script reads them: OK signs in, 112 and 113 ask for a two-step code, the codes it
    /// names as refusing the account refuse, any other NG is the site failing, and any other answer is not known. A
    /// refusal read as the site failing would post a wrong password again at every retry; a failure read as a refusal
    /// would stop every sign-in until the user saves the same password again.
    func testASignInsAnswersAreReadAsTheScriptReadsThem() throws {
        XCTAssertEqual(try RecorderGateway.account(signedInBy: answer(#"{"result": "OK", "user_data": \#(Self.accountFields)}"#)).tokenA, "token-a")
        XCTAssertEqual(failure { try RecorderGateway.account(signedInBy: answer(#"{"result": "NG", "code": "112"}"#)) }, .twoStepAsked)
        XCTAssertEqual(failure { try RecorderGateway.account(signedInBy: answer(#"{"result": "NG", "code": "113"}"#)) }, .twoStepAsked)
        XCTAssertEqual(failure { try RecorderGateway.account(signedInBy: answer(#"{"result": "NG", "code": "010"}"#)) }, .signInRefused)
        XCTAssertEqual(failure { try RecorderGateway.account(signedInBy: answer(#"{"result": "NG", "code": "110"}"#)) }, .signInRefused)
        XCTAssertEqual(failure { try RecorderGateway.account(signedInBy: answer(#"{"result": "NG", "code": "998"}"#)) }, .serverError)
        XCTAssertEqual(failure { try RecorderGateway.account(signedInBy: answer(#"{"result": "NG"}"#)) }, .serverError)
        XCTAssertEqual(failure { try RecorderGateway.account(signedInBy: answer(#"{"result": "NONE"}"#)) }, .unexpectedAnswer)
        XCTAssertEqual(failure { try RecorderGateway.account(signedInBy: answer(#"{"result": "OK"}"#)) }, .unexpectedAnswer)
    }

    /// A check's answers: OK refreshes the account, 998 is the site failing, any other NG asks for a sign-in. Read as
    /// signed out, a failing site would have every command sign in again; the other way, a lapsed sign-in would fail
    /// every command.
    func testAChecksAnswersAreReadAsTheScriptReadsThem() throws {
        XCTAssertEqual(try RecorderGateway.account(checkedBy: answer(#"{"result": "OK", "user_data": \#(Self.accountFields)}"#)).tokenB, "token-b")
        XCTAssertEqual(failure { try RecorderGateway.account(checkedBy: answer(#"{"result": "NG", "code": "998"}"#)) }, .serverError)
        XCTAssertEqual(failure { try RecorderGateway.account(checkedBy: answer(#"{"result": "NG", "code": "001"}"#)) }, .signedOut)
        XCTAssertEqual(failure { try RecorderGateway.account(checkedBy: answer(#"{"result": "NONE"}"#)) }, .unexpectedAnswer)
    }

    /// The punch is the script's click: the first button drawn with the punch's mark, the recorder its list holds
    /// (sorted by section code, the last marked selected), credential code 40, the punch token, the browser id, and the
    /// location and photo fields empty. A wrong button punches the other way; a wrong recorder punches another place.
    func testThePunchIsTheScriptsClick() throws {
        let account = try self.account(Self.accountFields)
        let now = Date(timeIntervalSince1970: 1_764_000_000)
        let clockIn = try fields(RecorderGateway.fields(of: .clockIn, account: account, browserID: "browser-1", at: now))
        let clockOut = try fields(RecorderGateway.fields(of: .clockOut, account: account, browserID: "browser-1", at: now))

        XCTAssertEqual(clockIn["id"], "16")
        XCTAssertEqual(clockOut["id"], "17")
        XCTAssertEqual(clockIn["timerecorder_id"], "r-b")
        XCTAssertEqual(clockIn["credential_code"], "40")
        XCTAssertEqual(clockIn["token"], "token-b")
        XCTAssertEqual(clockIn["user_token"], "user-token")
        XCTAssertEqual(clockIn["browser_id"], "browser-1")
        XCTAssertEqual(clockIn["highAccuracyFlg"], "false")
        for empty in ["latitude", "longitude", "highAcPos", "lowAcPos", "record_image"] {
            XCTAssertEqual(clockIn[empty], "", empty)
        }
    }

    /// The punch's time is the recorder's clock: UTC moved by the account's offset, the Mac's own time when the offset
    /// is 'not use'. The Mac's local time plus the offset would put a punch from a Mac in Japan nine hours ahead.
    func testThePunchsTimeIsUTCMovedByTheAccountsOffset() throws {
        let now = Date(timeIntervalSince1970: 1_764_000_000)
        func time(offset: String) throws -> String? {
            let account = try self.account(#"{"timerecorder": {"time_zone_offset": \#(offset), "record_button": [{"id": "1", "mark": "1"}]}}"#)
            return try fields(RecorderGateway.fields(of: .clockIn, account: account, browserID: "b", at: now))["unique_timestamp"]
        }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = .current
        local.dateFormat = "yyyyMMddHHmmss"

        XCTAssertEqual(try time(offset: #""32400000""#), "20251125010000")
        XCTAssertEqual(try time(offset: "-3600000"), "20251124150000")
        XCTAssertEqual(try time(offset: #""not use""#), local.string(from: now))
    }

    /// A recorder with no offset, or one not a number, gets no punch: its clock is not known, and read as no offset the
    /// punch would carry UTC's wall time, nine hours early in Japan, past the commit point.
    func testARecorderWithoutAUsableOffsetGetsNoPunch() throws {
        let unusable = [
            #"{"record_button": [{"id": "1", "mark": "1"}]}"#,
            #"{"time_zone_offset": "+09:00", "record_button": [{"id": "1", "mark": "1"}]}"#,
        ]
        for recorder in unusable {
            let account = try self.account(#"{"timerecorder": \#(recorder)}"#)
            XCTAssertEqual(failure { try RecorderGateway.fields(of: .clockIn, account: account, browserID: "b", at: Date()) }, .unexpectedAnswer, recorder)
        }
    }

    /// A recorder that asks of a punch a password, a photo or a location, or has no button for it, is refused before
    /// anything is sent: the app can give none of them, and a punch the account can't take sent anyway could land
    /// half-made.
    func testARecorderAPunchCantBeMadeOnIsRefusedBeforeASend() throws {
        let refused = [
            #"{"need_password": "1", "record_button": [{"id": "1", "mark": "1"}]}"#,
            #"{"use_camera_on_record_flag": "1", "record_button": [{"id": "1", "mark": "1"}]}"#,
            #"{"use_gps_flag": "1", "no_gps_no_record": "1", "record_button": [{"id": "1", "mark": "1"}]}"#,
            #"{"record_button": [{"id": "2", "mark": "2"}]}"#,
        ]
        for recorder in refused {
            let account = try self.account(#"{"timerecorder": \#(recorder)}"#)
            XCTAssertEqual(failure { try RecorderGateway.fields(of: .clockIn, account: account, browserID: "b", at: Date()) }, .unsupportedRecorder, recorder)
        }
        let locationAsked = try account(
            #"{"timerecorder": {"time_zone_offset": "32400000", "use_gps_flag": "1", "record_button": [{"id": "1", "mark": "1"}]}}"#
        )
        XCTAssertNoThrow(try RecorderGateway.fields(of: .clockIn, account: locationAsked, browserID: "b", at: Date()), "a location asked, not required")
    }

    private func answer(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func account(_ json: String) throws -> RecorderAccount {
        RecorderAccount(try answer(json))
    }

    private func fields(_ sent: [FormField]) -> [String: String] {
        Dictionary(sent.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    private func failure<T>(_ attempt: () throws -> T) -> SiteFailure? {
        do {
            _ = try attempt()
            return nil
        } catch {
            return error as? SiteFailure
        }
    }
}
