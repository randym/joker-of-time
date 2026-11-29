import XCTest
@testable import AppCore
@testable import HelperClient

/// The stop-work prompt is decided on the state a sync just read, one at a time. Decided on stale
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
        XCTAssertEqual(end(&prompting, .stopWork, .success(clockedIn)), .late(over: .minutes(30)))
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
        for outcome in [HelperOutcome.failed(.timeout, nil), .cancelled] {
            var prompting = StopWorkPrompting()
            _ = prompting.promptDue()
            XCTAssertNil(end(&prompting, .stopWork, outcome), "\(outcome)")
            XCTAssertTrue(prompting.promptDue(), "\(outcome)")
        }
    }

    func testAnotherSyncPromptsFromItsOwnReadOnceThePlannedEndHasComeAndNeverWhileTheStopWorkSyncIsPending() {
        var prompting = StopWorkPrompting()
        let later = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:30:00.000Z")
        XCTAssertEqual(end(&prompting, .wake, .success(later)), .late(over: .minutes(30)))
        XCTAssertTrue(prompting.promptDue(), "it asked for no sync of its own")
        let meanwhile = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:31:00.000Z")
        XCTAssertNil(end(&prompting, .manual, .success(meanwhile)), "the stop-work sync is pending")
    }

    /// Keep working past the planned end, by its button or by closing the prompt, holds back every sync's prompt for
    /// the nag's 15 minutes, a stop-work sync's too (the nag's asked before the answer, or a change of hours'), and
    /// starts the nag again, whose firing ends them: its sync prompts though the clock may not have reached their end
    /// (set back, or the timer a moment early). With no nag, as after a clock-out, the clock ends them, and the next
    /// day's prompt comes. Before the end Keep working does neither. A sync prompting inside them puts the prompt back
    /// moments after the user answered it; the nag's held puts it off 15 minutes more; a period no clock ends holds
    /// every later prompt.
    func testKeepWorkingPastThePlannedEndHoldsBackEverySyncsPromptUntilTheNagsSync() {
        var prompting = StopWorkPrompting()
        let state = SessionState(clockedIn, calendar: Timecards.tokyo)
        let beforeTheEnd = Timecards.at(24, 17, 59)
        XCTAssertFalse(prompting.keptWorking(state: state, workday: workday, now: beforeTheEnd))
        let wake = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:10:00.000Z")
        let insideItsInterval = beforeTheEnd.addingTimeInterval(11 * 60)
        let before = "Keep working before the end held nothing back"
        XCTAssertEqual(end(&prompting, .wake, .success(wake), at: insideItsInterval), .late(over: .minutes(10)), before)

        XCTAssertTrue(prompting.keptWorking(state: state, workday: workday, now: evening), "the nag starts again")
        let inside = Timecards.timecard(in: "09:00", syncedAt: "2026-11-24T09:44:59.000Z")
        let lastQuietSecond = evening.addingTimeInterval(StopWorkPrompting.nagInterval - 1)
        XCTAssertNil(end(&prompting, .manual, .success(inside), at: lastQuietSecond), "a menu sync inside them")
        _ = prompting.promptDue()
        XCTAssertNil(end(&prompting, .stopWork, .success(inside), at: lastQuietSecond), "a stop-work sync inside them")
        prompting.nagFired()
        XCTAssertTrue(prompting.promptDue(), "the held stop-work sync's end freed the nag's")
        let nagsSync = end(&prompting, .stopWork, .success(clockedIn), at: lastQuietSecond)
        XCTAssertEqual(nagsSync, .late(over: .minutes(44)), "the nag's sync, before their end by the clock")

        XCTAssertTrue(prompting.keptWorking(state: state, workday: workday, now: lastQuietSecond), "kept working again")
        let nextDay = Timecards.timecard(date: "2026-11-25", in: "09:00", syncedAt: "2026-11-25T09:10:00.000Z")
        _ = prompting.promptDue()
        let nextDaysSync = end(&prompting, .stopWork, .success(nextDay), at: Timecards.at(25, 18, 10))
        XCTAssertEqual(nextDaysSync, .late(over: .minutes(10)), "clocked out before the nag: the next day's prompt")
    }

    func testASyncJoinedToTheStopWorkSyncDecidesNothingOnTheSameRead() {
        var prompting = StopWorkPrompting()
        _ = prompting.promptDue()
        XCTAssertEqual(end(&prompting, .stopWork, .success(clockedIn)), .late(over: .minutes(30)))
        XCTAssertNil(end(&prompting, .wake, .success(clockedIn)))
    }

    /// How far over the late prompt says: whole minutes rounded down, under an hour in minutes alone, from an hour in
    /// hours and minutes, and nothing under a minute, which would read as not over at all. Rounded up, the prompt
    /// says a minute more than the timecard's times give.
    func testHowFarOverIsInWholeMinutesRoundedDownAndUnderAnHourInMinutesAlone() {
        let plannedEnd = Timecards.at(24, 18, 0)
        let over = { (seconds: TimeInterval) in TimeOver(from: plannedEnd, to: plannedEnd.addingTimeInterval(seconds)) }
        XCTAssertNil(over(59))
        XCTAssertEqual(over(25 * 60 + 59), .minutes(25))
        XCTAssertEqual(over(60 * 60), .hoursAndMinutes(hours: 1, minutes: 0))
        XCTAssertEqual(over(80 * 60 + 59), .hoursAndMinutes(hours: 1, minutes: 20))
    }
}
