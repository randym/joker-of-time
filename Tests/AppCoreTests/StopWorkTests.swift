import XCTest
@testable import AppCore
@testable import HelperClient

/// The stop-work prompt is decided on the state a sync just read, one at a time (requirement 13). Decided on stale
/// state, it asks a user who already clocked out to clock out; two at once stack prompts; a pending flag that sticks
/// stops every prompt for the rest of the day.
final class StopWorkTests: XCTestCase {
    private let workday: TimeInterval = 9 * 3600
    /// 18:30, past a 09:00 clock-in's planned end.
    private let evening = Timecards.at(24, 18, 30)
    private let clockedIn = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:00:00.000Z")

    private func end(
        _ prompting: inout StopWorkPrompting, _ source: SyncSource, _ outcome: HelperOutcome, at now: Date? = nil
    ) -> StopWorkPrompt? {
        let state = AppCommand.sync(source).response(after: outcome, retriesSoFar: 0, calendar: Timecards.tokyo).state
        return prompting.syncEnded(source, state: state, workday: workday, now: now ?? evening)
    }

    func testASecondDueWhileItsSyncIsPendingAsksForNone() {
        var prompting = StopWorkPrompting()
        XCTAssertTrue(prompting.promptDue())
        XCTAssertFalse(prompting.promptDue())
    }

    func testTheStopWorkSyncsOwnReadDecides() {
        var prompting = StopWorkPrompting()
        _ = prompting.promptDue()
        XCTAssertNil(end(&prompting, .stopWork, .success(Timecards.timecard())), "not clocked in: no prompt")
        _ = prompting.promptDue()
        XCTAssertEqual(end(&prompting, .stopWork, .success(clockedIn)), .late)
    }

    func testOnlyTheStopWorkSyncsReadPromptsBeforeThePlannedEnd() {
        let noon = Timecards.at(24, 12, 0)
        var stopWork = StopWorkPrompting()
        _ = stopWork.promptDue()
        XCTAssertEqual(end(&stopWork, .stopWork, .success(clockedIn), at: noon), .early)
        var background = StopWorkPrompting()
        XCTAssertNil(end(&background, .wake, .success(clockedIn), at: noon))
    }

    func testAFailedOrCancelledStopWorkSyncFreesTheNextDue() {
        for outcome in [HelperOutcome.failed(.timeout, nil), .cancelled, .credentialsRefused] {
            var prompting = StopWorkPrompting()
            _ = prompting.promptDue()
            XCTAssertNil(end(&prompting, .stopWork, outcome), "\(outcome)")
            XCTAssertTrue(prompting.promptDue(), "\(outcome)")
        }
    }

    func testAnotherSyncPromptsFromItsOwnReadOnceThePlannedEndHasComeAndNeverWhileTheStopWorkSyncIsPending() {
        var prompting = StopWorkPrompting()
        XCTAssertNil(end(&prompting, .wake, .success(clockedIn), at: Timecards.at(24, 12, 0)), "the end hasn't come")
        let later = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:30:00.000Z")
        XCTAssertEqual(end(&prompting, .wake, .success(later)), .late)
        XCTAssertTrue(prompting.promptDue(), "it asked for no sync of its own")
        let meanwhile = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:31:00.000Z")
        XCTAssertNil(end(&prompting, .manual, .success(meanwhile)), "the stop-work sync is pending")
    }

    func testASyncJoinedToTheStopWorkSyncDecidesNothingOnTheSameRead() {
        var prompting = StopWorkPrompting()
        _ = prompting.promptDue()
        XCTAssertEqual(end(&prompting, .stopWork, .success(clockedIn)), .late)
        XCTAssertNil(end(&prompting, .wake, .success(clockedIn)))
    }
}
