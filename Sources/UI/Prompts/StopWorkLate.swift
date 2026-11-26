import AppKit
import Foundation
import SwiftUI
import AppCore

struct StopWorkLate: PromptContent {
    static let icon: PromptIcon = .symbolWithGradient(
        "questionmark.circle.fill",
        LinearGradient(
            colors: [Color.red, Color(red: 0.9, green: 0.2, blue: 0.2)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    )
    static let title: String = L10n.string("stop_work.critical.title")
    static let message: String = L10n.string("stop_work.over.message")
    static let windowTitle: String = L10n.string("window.clock_out")
    private struct KeepWorkingButton: PromptButton {
        static let label: String = L10n.string("button.no_keep_working")
        static let notification: Notification.Name = .promptStopWorkKeepWorking
        static let keyboardShortcut: KeyboardShortcut? = .cancelAction
        static let role: ButtonRole? = .cancel
    }
    
    private struct ClockOutButton: PromptButton {
        static let label: String = L10n.string("button.yes_clock_out")
        static let notification: Notification.Name = .promptStopWorkClockOut
        static let keyboardShortcut: KeyboardShortcut? = .defaultAction
        static let role: ButtonRole? = nil
    }
    
    static let buttons: [any PromptButton.Type] = [KeepWorkingButton.self, ClockOutButton.self]
    /// Closed unanswered, the prompt is put away, not a clock-out: Keep working, which starts the nag again.
    static let closeButton: (any PromptButton.Type)? = KeepWorkingButton.self

    /// Shown with how far past the planned end the sync that decided it read, when it is a minute or more.
    @MainActor @discardableResult
    static func present(over: TimeOver?, showing: PromptShowing = .asked) -> NSPanel {
        PromptPresenter.present(content: Self.self, detail: over.map(overLine), showing: showing)
    }

    static func overLine(_ over: TimeOver) -> String {
        switch over {
        case .minutes(let minutes):
            return L10n.string("stop_work.over.by_minutes", minutes)
        case .hoursAndMinutes(let hours, let minutes):
            return L10n.string("stop_work.over.by_hours_minutes", hours, minutes)
        }
    }
}
