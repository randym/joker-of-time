import Foundation
import SwiftUI
import HelperClient

/// The punch was sent and the sync after it didn't show it: it may or may not have landed, and only the site can tell.
/// Never followed by a second punch.
struct PunchUnconfirmed: PromptContent {
    static let icon: PromptIcon = .symbolWithGradient(
        "questionmark.circle.fill",
        LinearGradient(
            colors: [Color.yellow, Color.orange],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    )
    static let title: String = L10n.string("alert.punch_unconfirmed.title")
    static let message: String = L10n.string("alert.punch_unconfirmed.message")
    static let windowTitle: String = L10n.string("window.title")
    private struct DismissButton: PromptButton {
        static let label: String = L10n.string("alert.ok")
        static let notification: Notification.Name = .promptPunchUnconfirmedDismiss
        static let keyboardShortcut: KeyboardShortcut? = nil
    }

    static let buttons: [any PromptButton.Type] = [DismissButton.self]

    /// Shown with the timecard the sync after the punch read, when it read one.
    @MainActor
    static func present(showing timecard: Timecard?) {
        PromptPresenter.present(content: Self.self, detail: timecard.map(timecardLine))
    }

    static func timecardLine(_ timecard: Timecard) -> String {
        L10n.string("alert.punch_unconfirmed.timecard", timecard.clockedInAt ?? "—", timecard.clockedOutAt ?? "—")
    }
}
