import XCTest
@testable import HelperClient

/// Ids and lines (requirement 5): an answer is a whole line, in the contract's shape, carrying the id of the request in
/// flight.
final class ProtocolTests: FakeHelperTestCase {
    /// A line that arrives in two reads is read whole. Taken read by read, half an answer is a protocol fault, and the
    /// user is told something went wrong whenever the pipe happens to split a line.
    func testAnAnswerWrittenInTwoPartsIsReadWhole() throws {
        let read = timecard(in: "09:00", out: nil)
        try startQueue(plan: ["split " + ok(read)])
        let sync = ask(.sync)
        wait(for: [sync], timeout: 5)

        XCTAssertEqual(outcome("sync"), .success(read))
    }

    /// Another request's id, a line that is not a response, or a code outside the contract's thirteen is a protocol
    /// fault: the helper is ended, so the next request goes to a new one, and the command's state is unknown. Taken as
    /// an answer, a stray line reports some other result as this command's.
    func testAProtocolFaultEndsTheHelperAndLeavesTheStateUnknown() throws {
        try startQueue(plan: [
            #"{"id":"sync-99","ok":true}"#,
            "this is not a response",
            #"{"id":"@ID@","ok":false,"error":"made_up_code"}"#,
        ])
        for fault in ["another id", "not a response", "a code outside the thirteen"] {
            let sync = ask(.sync, as: fault)
            wait(for: [sync], timeout: 5)
            XCTAssertEqual(outcome(fault), .stateUnknown, fault)
        }

        XCTAssertEqual(namesRead(), ["sync", "sync", "sync"])
        XCTAssertEqual(Set(pidsRead()).count, 3)
    }

    /// punch_unconfirmed answered to a sync is a protocol fault: the contract gives it only after a click, to clock-in
    /// and clock-out. Taken as the sync's answer, it tells the user a punch may not have landed when none was sent.
    func testPunchUnconfirmedAnsweredToASyncIsAProtocolFault() throws {
        try startQueue(plan: [failed(.punchUnconfirmed), ok()])
        let sync = ask(.sync)
        wait(for: [sync], timeout: 5)
        let next = ask(.sync, as: "the next sync")
        wait(for: [next], timeout: 5)

        XCTAssertEqual(outcome("sync"), .stateUnknown)
        XCTAssertEqual(Set(pidsRead()).count, 2)
    }
}
