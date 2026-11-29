import Foundation
import HelperClient

/// One ask of the queue, and the tag its turn's completions hear: a sync asked while one waits joins it, and each ask's
/// completion is called with the one outcome and every ask the turn answered.
public struct CommandAsk: Sendable {
    /// The controller's own count of its asks. Nothing decides by it: it is the one thing two equal asks joined to one
    /// turn don't share, so it tells which completion carries the turn out, and which asks came before a stop.
    public let number: Int
    public let command: AppCommand
    /// The retries already run of this command: none unless it is a retry, or took a pending one over.
    public let retriesSoFar: Int

    /// Whether this ask's completion carries the turn out. Every completion hears the same callers, so only the one
    /// whose ask heads them does, and the turn is carried out once.
    public func isFirst(of callers: [CommandAsk]) -> Bool {
        callers.first?.number == number
    }

    /// The one response to every ask a turn answered. The most demanding ask decides the notice and the retry: the
    /// user's own, who waits on the answer, over the stop-work sync over a background one, the first among equals.
    /// Decided per ask, a manual Sync joined to a wake would tell the user and retry behind them too. The reachability
    /// and the state are the outcome's; Start Work is considered when any background ask's would be.
    public static func response(
        to callers: [CommandAsk], after outcome: HelperOutcome, calendar: Calendar
    ) -> CommandResponse {
        let responses = callers.map {
            $0.command.response(after: outcome, retriesSoFar: $0.retriesSoFar, calendar: calendar)
        }
        guard let highest = callers.map(\.command.precedence).max(),
              let deciding = callers.firstIndex(where: { $0.command.precedence == highest }) else {
            preconditionFailure("a turn's end is heard only by the asks it answered, so it has at least one")
        }
        let decided = responses[deciding]
        return CommandResponse(
            siteReachable: decided.siteReachable,
            retry: decided.retry,
            notice: decided.notice,
            state: decided.state,
            considersStartWork: responses.contains(where: \.considersStartWork)
        )
    }
}

/// The controller's count of its asks, and where the latest stop fell in it. A value the controller holds on main.
public struct AskNumbering {
    private var asksMade = 0
    /// The number of the first ask made after the latest stop.
    private var firstAfterStop = 1

    public init() {}

    /// A new ask, numbered after every ask made before it.
    public mutating func ask(_ command: AppCommand, retriesSoFar: Int) -> CommandAsk {
        asksMade += 1
        return CommandAsk(number: asksMade, command: command, retriesSoFar: retriesSoFar)
    }

    /// The controller stopped the queue: every ask made so far is from before it.
    public mutating func markStop() {
        firstAfterStop = asksMade + 1
    }

    /// False for an ask made before the latest stop. Its turn may still answer, for credentials the stop came to
    /// replace: carried out, it would apply the replaced account's day, or tell the user of credentials already
    /// replaced.
    public func isCurrent(_ ask: CommandAsk) -> Bool {
        ask.number >= firstAfterStop
    }
}
