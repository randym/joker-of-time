import Foundation
import HelperClient

/// One stop-work prompt at a time, each decided on the timecard a sync just read. A value the app holds on main.
public struct StopWorkPrompting {
    private var stopWorkSyncPending = false
    private var lastDecidedRead: Timecard?

    public init() {}

    /// The planned end's timer, the nag or a change of hours made the prompt due. True when the app should ask for the
    /// stop-work sync now; false while one is pending.
    public mutating func promptDue() -> Bool {
        guard !stopWorkSyncPending else { return false }
        stopWorkSyncPending = true
        return true
    }

    /// A sync ended: the prompt to show, if any. The stop-work sync's read decides in any wording; another sync's
    /// success only once the planned end has come, and never while the stop-work sync is pending.
    public mutating func syncEnded(
        _ source: SyncSource, outcome: HelperOutcome, workday: TimeInterval, now: Date, calendar: Calendar
    ) -> StopWorkPrompt? {
        if source == .stopWork {
            // Any end frees it: one that failed or was cancelled would otherwise hold back every due for the day.
            stopWorkSyncPending = false
        } else if stopWorkSyncPending {
            return nil
        }
        // A sync that joined another ends on the same read; the first to end decided it.
        guard case .success(let read?) = outcome, read != lastDecidedRead else { return nil }
        lastDecidedRead = read
        guard let prompt = SessionState(read, calendar: calendar)?.stopWorkPrompt(workday: workday, now: now) else {
            return nil
        }
        return source == .stopWork || prompt != .early ? prompt : nil
    }
}
