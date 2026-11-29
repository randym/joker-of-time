import Foundation

/// A row of the timecard as the admin side shows it: the text of its four cells.
struct TimecardRow: Equatable {
    let date: String
    let dayType: String
    let start: String
    let end: String
}

/// The punches a row shows, each HH:mm or nil.
struct Punches: Equatable {
    let clockedInAt: String?
    let clockedOutAt: String?
}

/// What a command read of the timecard: today's row, and yesterday's punches when the page shows its row, which it
/// doesn't when today begins the page's period.
struct TimecardRead: Equatable {
    let today: Timecard
    let yesterday: Punches?
}

/// The days a command reads, taken once as it starts: one that runs past midnight still reads the rows it began with.
/// In the Mac's time zone, on the Gregorian calendar the timecard writes.
struct CommandDays {
    let today: Date
    /// A moment of yesterday: the second before today began.
    let yesterday: Date
    fileprivate let calendar: Calendar

    init(now: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        self.calendar = calendar
        today = now
        yesterday = calendar.startOfDay(for: now).addingTimeInterval(-1)
    }
}

/// The timecard's rows, as the page's cells give them, read for today and yesterday.
enum TimecardRows {
    /// Today's row as the timecard, read at the time given, and yesterday's punches. No row for today is a failure:
    /// the page shows another period, or another page altogether.
    static func read(_ rows: [TimecardRow], on days: CommandDays, at readAt: Date) throws -> TimecardRead {
        guard let row = row(for: days.today, in: rows, days.calendar) else { throw SiteFailure.noRowForToday }
        let calendar = days.calendar
        let today = Timecard(
            date: String(
                format: "%04d-%02d-%02d", calendar.component(.year, from: days.today),
                calendar.component(.month, from: days.today), calendar.component(.day, from: days.today)
            ),
            // Blank is a working day not yet punched.
            isWorkingDay: row.dayType == "平日" || row.dayType.isEmpty,
            clockedInAt: time(in: row.start),
            clockedOutAt: time(in: row.end),
            syncedAt: Self.instant.string(from: readAt)
        )
        return TimecardRead(today: today, yesterday: yesterday(in: rows, on: days))
    }

    /// Yesterday's punches, when its row is among the rows: on today's page, or the previous period's.
    static func yesterday(in rows: [TimecardRow], on days: CommandDays) -> Punches? {
        row(for: days.yesterday, in: rows, days.calendar).map {
            Punches(clockedInAt: time(in: $0.start), clockedOutAt: time(in: $0.end))
        }
    }

    /// The first H:MM in a cell, zero-padded: a cell may hold a sign (認, C) before its time, and an end past
    /// midnight its date.
    static func time(in cell: String) -> String? {
        guard let found = cell.range(of: "[0-9]{1,2}:[0-9]{2}", options: .regularExpression) else { return nil }
        let time = String(cell[found])
        return time.count == 4 ? "0" + time : time
    }

    private static let instant: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// The row whose date cell holds the day's MM/DD.
    private static func row(for day: Date, in rows: [TimecardRow], _ calendar: Calendar) -> TimecardRow? {
        let monthDay = String(format: "%02d/%02d", calendar.component(.month, from: day), calendar.component(.day, from: day))
        return rows.first { $0.date.contains(monthDay) }
    }
}
