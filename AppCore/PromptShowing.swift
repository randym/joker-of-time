import Foundation

/// How a prompt is shown: asked by the session, or a sample of it, from the Develop menu or a screenshot launch.
public enum PromptShowing {
    case asked
    case sample

    /// A prompt's answer, from a button or the close button that stands for one, posted on the center only when the
    /// prompt was asked. A sample's buttons are the real prompt's: posted, a sample stop-work prompt's Return would
    /// clock the user out, and its Escape would start the nag.
    public func answer(_ name: Notification.Name, on center: NotificationCenter = .default) {
        guard self == .asked else { return }
        center.post(name: name, object: nil)
    }
}
