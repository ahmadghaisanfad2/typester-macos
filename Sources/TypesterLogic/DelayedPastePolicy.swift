import Foundation

/// Where a transcript goes when cleanup delayed its paste and the user may
/// have switched apps meanwhile. Pure, so it is unit tested; AppDelegate acts
/// on the answer.
public enum DelayedPastePolicy {
    public enum Action: Equatable, Sendable {
        /// Paste into the front app now (no target, or it is still in front).
        case pasteNow
        /// Bring the dictated app back to the front, then paste.
        case refocusThenPaste
        /// The dictated app has quit: put the text on the clipboard.
        case copyToClipboard
    }

    /// - Parameters:
    ///   - target: the app dictated into; `nil` when the paste was not delayed.
    ///   - frontmost: the app in front now.
    ///   - targetIsRunning: whether `target` is still running.
    public static func action(target: pid_t?, frontmost: pid_t?, targetIsRunning: Bool) -> Action {
        guard let target, frontmost != target else { return .pasteNow }
        return targetIsRunning ? .refocusThenPaste : .copyToClipboard
    }
}
