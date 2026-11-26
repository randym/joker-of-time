import Foundation
import HelperClient

/// The day's session as the helper's timecard shows it.
public struct SessionState: Equatable {
    public let isWorkingDay: Bool
    public let clockedInAt: Date?
    public let clockedOutAt: Date?
    /// When the timecard was read, as it gives it: two reads of the same session are told apart by it.
    public let syncedAt: String

    /// Nil when the timecard's date or one of its times can't be placed (the contract writes YYYY-MM-DD and HH:mm): a
    /// read the app can't place is not applied.
    public init?(_ timecard: Timecard, calendar: Calendar) {
        do {
            let day = try Self.startOfDay(timecard.date, calendar: calendar)
            clockedInAt = try timecard.clockedInAt.map { try Self.time($0, on: day, calendar: calendar) }
            clockedOutAt = try timecard.clockedOutAt.map { try Self.time($0, on: day, calendar: calendar) }
        } catch {
            return nil
        }
        isWorkingDay = timecard.isWorkingDay
        syncedAt = timecard.syncedAt
    }

    public var isWorking: Bool { clockedInAt != nil && clockedOutAt == nil }

    /// Clocked out: no clock-in again until the next day.
    public var isDoneForTheDay: Bool { clockedOutAt != nil }

    /// 1.1.0's condition for offering Start Work.
    public var offersStartWork: Bool { !isWorking && !isDoneForTheDay && isWorkingDay }

    /// When the planned hours end; nil unless working.
    public func plannedEnd(workday: TimeInterval) -> Date? {
        guard isWorking, let clockedInAt else { return nil }
        return clockedInAt.addingTimeInterval(workday)
    }

    /// Nil unless working. On time is the exact instant, as 1.1.0 had it: a timer's prompt comes after it and is late,
    /// so on time is unreachable in practice.
    public func stopWorkPrompt(workday: TimeInterval, now: Date) -> StopWorkPrompt? {
        guard let plannedEnd = plannedEnd(workday: workday) else { return nil }
        if now > plannedEnd { return .late(over: TimeOver(from: plannedEnd, to: now)) }
        if now == plannedEnd { return .onTime }
        return .early
    }

    /// A date or time of the read that can't be placed: thrown by each part, and caught once, in init.
    private struct Unplaceable: Error {}

    private static let digits = Set("0123456789")

    private static func startOfDay(_ date: String, calendar: Calendar) throws -> Date {
        let fields = date.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.map(\.count) == [4, 2, 2], fields.allSatisfy({ $0.allSatisfy(digits.contains) }) else {
            throw Unplaceable()
        }
        let components = DateComponents(year: Int(fields[0]), month: Int(fields[1]), day: Int(fields[2]))
        guard components.isValidDate(in: calendar), let day = calendar.date(from: components) else { throw Unplaceable() }
        return day
    }

    /// Hours 24 to 47 are the next day's: the helper passes on whatever hour the timecard shows, and a time past
    /// midnight is written on its shift's day. An hour of 48 or more is past the next day, which no shift of this day
    /// reaches, so the read isn't placed.
    private static func time(_ time: String, on day: Date, calendar: Calendar) throws -> Date {
        let fields = time.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.map(\.count) == [2, 2], fields.allSatisfy({ $0.allSatisfy(digits.contains) }),
              let hours = Int(fields[0]), let minutes = Int(fields[1]), hours < 48, minutes < 60,
              let placed = calendar.date(byAdding: .minute, value: hours * 60 + minutes, to: day) else {
            throw Unplaceable()
        }
        return placed
    }
}
