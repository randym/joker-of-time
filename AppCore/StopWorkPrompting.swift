import Foundation

/// The stop-work prompt's three wordings, by where the planned end falls; a late one with how far past it.
public enum StopWorkPrompt: Equatable {
    case early
    case onTime
    case late(over: TimeOver?)
}

/// How far past the planned end, as the late prompt says it: whole minutes, rounded down, under an hour in minutes
/// alone. None under a minute, which would read as not over at all.
public enum TimeOver: Equatable {
    case minutes(Int)
    case hoursAndMinutes(hours: Int, minutes: Int)

    init?(from plannedEnd: Date, to now: Date) {
        let minutes = Int(now.timeIntervalSince(plannedEnd) / 60)
        guard minutes > 0 else { return nil }
        self = minutes < 60 ? .minutes(minutes) : .hoursAndMinutes(hours: minutes / 60, minutes: minutes % 60)
    }
}

/// One stop-work prompt at a time, each decided on the state a sync just read. A value the app holds on main.
public struct StopWorkPrompting {
    /// Past the planned end, after Keep working, the prompt comes back by the nag this long after, and no other
    /// sync's prompt comes before it.
    public static let nagInterval: TimeInterval = 15 * 60

    private var stopWorkSyncPending = false
    private var lastDecidedState: SessionState?
    /// The end of the nag's interval after Keep working: until then no sync prompts. The nag's firing ends it sooner
    /// when the clock disagrees; the clock ends it when no nag fires, as after a clock-out.
    private var quietUntil: Date?

    public init() {}

    /// The planned end's timer, the nag or a change of hours made the prompt due. True when the app should ask for the
    /// stop-work sync now; false while one is pending.
    public mutating func promptDue() -> Bool {
        guard !stopWorkSyncPending else { return false }
        stopWorkSyncPending = true
        return true
    }

    /// Keep working was answered, by its button or by closing the prompt. Past the planned end it starts the nag's
    /// interval, in which no sync prompts, and is true: the nag starts again, to prompt at its end. Before the end,
    /// nothing: the planned end's own timer prompts.
    public mutating func keptWorking(state: SessionState?, workday: TimeInterval, now: Date) -> Bool {
        guard let plannedEnd = state?.plannedEnd(workday: workday), now >= plannedEnd else { return false }
        quietUntil = now.addingTimeInterval(Self.nagInterval)
        return true
    }

    /// The nag fired: its interval after Keep working is over, though the clock may not say so (set back, or the timer
    /// a moment early), so the stop-work sync it asks decides.
    public mutating func nagFired() {
        quietUntil = nil
    }

    /// A sync ended, with the state its response carries: the prompt to show, if any. The stop-work sync's read decides
    /// in any wording, another sync's only once the planned end has come and never while the stop-work sync is pending.
    /// None decides in the nag's interval after Keep working, not even a stop-work sync asked before the answer or by a
    /// change of hours, which would put back the prompt just answered; the nag's firing ends the interval.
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
        guard !isQuiet(at: now) else { return nil }
        // A sync that joined another ends on the same read; the first to end decided it.
        guard let state, state != lastDecidedState else { return nil }
        lastDecidedState = state
        guard let prompt = state.stopWorkPrompt(workday: workday, now: now) else { return nil }
        return source == .stopWork || prompt != .early ? prompt : nil
    }

    private func isQuiet(at now: Date) -> Bool {
        guard let quietUntil else { return false }
        return now < quietUntil
    }
}
