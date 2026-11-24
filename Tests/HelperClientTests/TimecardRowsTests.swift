import XCTest
@testable import HelperClient

/// The timecard's rows read as stage 1 read them (requirement 14).
final class TimecardRowsTests: XCTestCase {
    private let readAt = Date(timeIntervalSince1970: 1_795_510_800)

    /// Today's row is the timecard, dated the day the command began, and yesterday's punches come with it when its
    /// row is on the page: a clock-out past midnight closes yesterday's shift.
    func testTodaysRowIsTheTimecardWithYesterdaysPunches() throws {
        let read = try TimecardRows.read([
            row("11/23（日）", "平日", start: "C 22:00", end: ""),
            row("11/24（月）", "平日", start: "C 09:00", end: "認 18:30"),
        ], on: days(2026, 11, 24), at: readAt)

        XCTAssertEqual(read.today, Timecard(
            date: "2026-11-24", isWorkingDay: true, clockedInAt: "09:00", clockedOutAt: "18:30",
            syncedAt: "2026-11-24T09:00:00.000Z"
        ))
        XCTAssertEqual(read.yesterday, Punches(clockedInAt: "22:00", clockedOutAt: nil))
    }

    /// A punch is the cell's first hours and minutes, zero-padded, past its sign (C, 認) or the date an end past
    /// midnight carries. Read otherwise, a punch would be missed, or a date read as one.
    func testAPunchIsTheCellsFirstHoursAndMinutes() {
        XCTAssertEqual(TimecardRows.time(in: "C 9:05"), "09:05")
        XCTAssertEqual(TimecardRows.time(in: "認 18:30"), "18:30")
        XCTAssertEqual(TimecardRows.time(in: "11/25 01:30"), "01:30")
        XCTAssertNil(TimecardRows.time(in: ""))
        XCTAssertNil(TimecardRows.time(in: "--"))
    }

    /// A working day is 平日, or blank (a working day not yet punched); any other type is a day off, which the app
    /// starts no work for.
    func testAWorkingDayIsAWeekdayOrBlank() throws {
        func working(_ type: String) throws -> Bool {
            try TimecardRows.read([row("11/24（月）", type, start: "", end: "")], on: days(2026, 11, 24), at: readAt).today.isWorkingDay
        }
        XCTAssertTrue(try working("平日"))
        XCTAssertTrue(try working(""))
        XCTAssertFalse(try working("法定休日"))
        XCTAssertFalse(try working("法定外休日"))
    }

    /// No row for today is a failure, and on a period's first day yesterday is off the page: a clock-out then turns to
    /// the previous period for it.
    func testNoRowForTodayFailsAndYesterdayMayBeOffThePage() throws {
        let firstOfMonth = try TimecardRows.read([row("12/01（火）", "", start: "", end: "")], on: days(2026, 12, 1), at: readAt)
        XCTAssertNil(firstOfMonth.yesterday)
        XCTAssertThrowsError(try TimecardRows.read([row("11/23（日）", "平日", start: "", end: "")], on: days(2026, 11, 24), at: readAt)) {
            XCTAssertEqual($0 as? SiteFailure, .noRowForToday)
        }
    }

    private func row(_ date: String, _ type: String, start: String, end: String) -> TimecardRow {
        TimecardRow(date: date, dayType: type, start: start, end: end)
    }

    private func days(_ year: Int, _ month: Int, _ day: Int) -> CommandDays {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return CommandDays(now: DateComponents(calendar: calendar, year: year, month: month, day: day, hour: 10).date!)
    }
}
