import SwiftUI
import AppKit
import Foundation
import AppCore

// MARK: - Icon

enum PromptIcon {
    case symbol(String, Color)
    case symbolWithGradient(String, LinearGradient)
    
    @ViewBuilder
    var view: some View {
        switch self {
        case .symbol(let name, let color):
            Image(systemName: name)
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(color)
                .symbolRenderingMode(.hierarchical)
        case .symbolWithGradient(let name, let gradient):
            Image(systemName: name)
                .font(.system(size: 36, weight: .medium))
                .foregroundStyle(gradient)
                .symbolRenderingMode(.hierarchical)
        }
    }
}

// MARK: - Button Protocol

protocol PromptButton {
    static var label: String { get }
    static var notification: Notification.Name { get }
    static var keyboardShortcut: KeyboardShortcut? { get }
}

// MARK: - Content Protocol

protocol PromptContent {
    static var icon: PromptIcon { get }
    static var title: String { get }
    static var message: String { get }
    static var windowTitle: String { get }
    static var buttons: [any PromptButton.Type] { get }
    /// The button the panel's close button stands for: closed by the user, the prompt is answered as that button
    /// answers it. None by default, and the close only closes.
    static var closeButton: (any PromptButton.Type)? { get }
    @MainActor static func present()
}

extension PromptContent {
    static var closeButton: (any PromptButton.Type)? { nil }

    @MainActor
    static func present() {
        PromptPresenter.present(content: Self.self)
    }
}

// MARK: - Shared View

struct PromptView<Content: PromptContent>: View {
    let content: Content.Type
    /// A line under the message for what only this showing knows, such as a timecard.
    let detail: String?
    let showing: PromptShowing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Icon + title + message
            HStack(alignment: .top, spacing: 14) {
                Content.icon.view
                
                VStack(alignment: .leading, spacing: 8) {
                    Text(Content.title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(Content.message)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 20)
            
            // Buttons
            HStack(spacing: 10) {
                Spacer()
                ForEach(Array(Content.buttons.enumerated()), id: \.offset) { index, buttonType in
                    let shortcut = buttonType.keyboardShortcut ?? .defaultAction

                    Button(buttonType.label) {
                        PromptPresenter.closeIfOpen()
                        showing.answer(buttonType.notification)
                    }.keyboardShortcut(shortcut)
                }
            }
        }
        .padding(24)
        .frame(width: 400)
        .background(.regularMaterial)
    }
}

// MARK: - Presenter

@MainActor
enum PromptPresenter {
    private static weak var currentPanel: NSPanel?
    /// The open panel's delegate, when its close button stands for a button: held here, as a window holds its delegate
    /// weakly.
    private static var closeAnswer: PromptCloseAnswer?

    /// Close the prompt panel if it is open. Call on main.
    static func closeIfOpen() {
        currentPanel?.close()
        currentPanel = nil
    }
    
    /// Present a prompt with the given content, closing the one open first: one prompt at a time. A sample, from the
    /// Develop menu or a screenshot launch, is no prompt the session asked: its buttons and its close answer nothing.
    /// Answers the panel. Call on main.
    @discardableResult
    static func present<Content: PromptContent>(
        content: Content.Type, detail: String? = nil, showing: PromptShowing = .asked
    ) -> NSPanel {
        closeIfOpen()
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = Content.windowTitle
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level.statusBar
        panel.hidesOnDeactivate = false
        panel.contentMinSize = NSSize(width: 420, height: 220)
        closeAnswer = Content.closeButton.map { PromptCloseAnswer($0, showing: showing) }
        panel.delegate = closeAnswer
        currentPanel = panel

        let view = PromptView(content: content, detail: detail, showing: showing)
        let hosting = NSHostingController(rootView: view)
        panel.contentViewController = hosting
        panel.center()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        return panel
    }
}

/// A prompt's close button, answered as the button it stands for.
@MainActor
private final class PromptCloseAnswer: NSObject, NSWindowDelegate {
    private let button: any PromptButton.Type
    private let showing: PromptShowing

    init(_ button: any PromptButton.Type, showing: PromptShowing) {
        self.button = button
        self.showing = showing
    }

    /// Asked only when the user closes the panel (its close button, ⌘W), never when the presenter closes it for the
    /// next prompt: only the user's close is an answer.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        AppLogger.info("User: prompt closed by its close button")
        showing.answer(button.notification)
        return true
    }
}
