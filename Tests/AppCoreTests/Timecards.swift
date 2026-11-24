import Foundation
@testable import HelperClient

/// Timecards as the helper writes them (src/timecard.ts), on a fixed calendar so a time lands where a test says.
enum Timecards {
    static let tokyo: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()

    static func timecard(
        date: String = "2026-11-24", isWorkingDay: Bool = true, in clockedInAt: String? = nil,
        out clockedOutAt: String? = nil, syncedAt: String = "2026-11-24T00:00:00.000Z"
    ) -> Timecard {
        Timecard(
            date: date, isWorkingDay: isWorkingDay, clockedInAt: clockedInAt, clockedOutAt: clockedOutAt,
            syncedAt: syncedAt
        )
    }

    /// An instant in November 2026, Tokyo time.
    static func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        DateComponents(calendar: tokyo, year: 2026, month: 11, day: day, hour: hour, minute: minute).date!
    }
}
