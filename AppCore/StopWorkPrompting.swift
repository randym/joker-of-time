import Foundation

/// The stop-work prompt's three wordings, by where the planned end falls.
public enum StopWorkPrompt: Equatable {
    case early
    case onTime
    case late
}

/// One stop-work prompt at a time, each decided on the state a sync just read. A value the app holds on main.
public struct StopWorkPrompting {
    private var stopWorkSyncPending = false
    private var lastDecidedState: SessionState?

    public init() {}

    /// The planned end's timer, the nag or a change of hours made the prompt due. True when the app should ask for the
    /// stop-work sync now; false while one is pending.
    public mutating func promptDue() -> Bool {
        guard !stopWorkSyncPending else { return false }
        stopWorkSyncPending = true
        return true
    }

    /// A sync ended, with the state its response carries: the prompt to show, if any. The stop-work sync's read decides
    /// in any wording; another sync's only once the planned end has come, and never while the stop-work sync is pending.
    public mutating func syncEnded(
        _ source: SyncSource, state: SessionState?, workday: TimeInterval, now: Date
    ) -> StopWorkPrompt? {
        if source == .stopWork {
            // Any end frees it: one that failed or was cancelled would otherwise hold back every due until the
            // credentials change or the app quits.
            stopWorkSyncPending = false
        } else if stopWorkSyncPending {
            return nil
        }
        // A sync that joined another ends on the same read; the first to end decided it.
        guard let state, state != lastDecidedState else { return nil }
        lastDecidedState = state
        guard let prompt = state.stopWorkPrompt(workday: workday, now: now) else { return nil }
        return source == .stopWork || prompt != .early ? prompt : nil
    }
}
