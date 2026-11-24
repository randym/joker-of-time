import XCTest
@testable import HelperClient

final class ContractTests: XCTestCase {
    /// Every code the contract names decodes to its own case, a failure keeps the timecard it carried, and a code
    /// outside the thirteen decodes to nothing, a protocol fault, not unknown. A misspelt raw value would turn that code
    /// into a protocol fault: the helper ended and the user told "something went wrong" for, say, already clocked in.
    func testEachOfTheContractsThirteenCodesDecodesToItsOwnCase() {
        // As written in src/contract.ts, ErrorCode.
        let contractCodes = [
            "authentication_required", "invalid_credentials", "already_clocked_in", "not_clocked_in",
            "already_clocked_out", "punch_unconfirmed", "unreadable_timecard", "not_found", "server_error",
            "site_unreachable", "timeout", "invalid_request", "unknown",
        ]
        var decoded: [HelperErrorCode] = []
        for code in contractCodes {
            let line = Data(#"{"id":"sync-1","ok":false,"error":"\#(code)"}"#.utf8)
            guard let answer = HelperResponse.decode(line)?.answer, case .failed(let decodedCode, _) = answer else {
                XCTFail("\(code) did not decode to a failure")
                continue
            }
            decoded.append(decodedCode)
        }
        XCTAssertEqual(Set(decoded).count, contractCodes.count)
        XCTAssertEqual(HelperErrorCode.allCases.count, contractCodes.count)
        XCTAssertNil(HelperResponse.decode(Data(#"{"id":"sync-1","ok":false,"error":"made_up_code"}"#.utf8)))

        let withTimecard = Data(
            #"{"id":"clock-in-2","ok":false,"error":"already_clocked_in","timecard":{"date":"2026-11-24","isWorkingDay":true,"clockedInAt":"09:00","clockedOutAt":null,"syncedAt":"2026-11-24T00:30:00.000Z"}}"#.utf8
        )
        let timecard = Timecard(
            date: "2026-11-24", isWorkingDay: true, clockedInAt: "09:00", clockedOutAt: nil,
            syncedAt: "2026-11-24T00:30:00.000Z"
        )
        XCTAssertEqual(
            HelperResponse.decode(withTimecard),
            HelperResponse(id: "clock-in-2", answer: .failed(.alreadyClockedIn, timecard))
        )
    }
}
