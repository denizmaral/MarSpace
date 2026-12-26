import AppKit
import Common

/// macOS reports that a window was moved or resized (`movedObs`, `resizedObs`), on the thread of its app. It reports the
/// frames of MarSpace too, and what follows from a report is a refresh session: whose frame it is, the window tells (see
/// `Window.wasMovedBySomebodyElse(to:)`), and it's asked where it is right here. The jobs of the app run on the same thread,
/// so its answer is never from the middle of one of them
/// - Parameter withMouse: the user moves or resizes the window with the mouse
func frameWasReported(
    _ ax: AXUIElement, _ notif: CFString, withMouse: @escaping @MainActor @Sendable (Window, RefreshSessionEvent, RunSessionGuard) -> Void,
) {
    let start = ContinuousClock.now
    let nativeWindowId = ax.containingNativeWindowId()
    let pid = ax.pid
    let frame = axRect(of: ax)
    let duration = ContinuousClock.now - start
    let event = RefreshSessionEvent.ax(notif as String)
    if duration <= Window.slowFitting {
        perfLogger.debug("where a window is: reads=2 ms=\(duration.milliseconds, privacy: .public)")
    } else {
        perfLogger.error("slow answer to where a window is: pid=\(pid ?? 0, privacy: .public) \(event, privacy: .public) ms=\(duration.milliseconds, privacy: .public)")
    }
    Task.startUnstructured { @MainActor in
        FocusBorderController.shared.stackingMayHaveChanged()
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        let window = nativeWindowId.flatMap { id in pid.flatMap { Window.get(byNativeId: id, pid: $0) } }
        try await followFrameReport(of: window, pid: pid, at: frame, event) { withMouse($0, event, token) }
    }
}

/// - Parameter window: nil: MarSpace doesn't have it, or not yet
/// - Parameter frame: where the window is. nil: its app didn't tell
@MainActor
func followFrameReport(
    of window: Window?, pid: pid_t?, at frame: Rect?, _ event: RefreshSessionEvent, withMouse: @MainActor (Window) -> Void,
) async throws {
    if let window {
        let isOfSomebodyElse = window.wasMovedBySomebodyElse(to: frame)
        // The text is made only while the log is streamed: a drag reports many times a second
        layoutLogger.debug("window \(window.windowId, privacy: .public) \(event, privacy: .public): \(isOfSomebodyElse ? "moved by somebody else" : "own frame", privacy: .public)")
        if !isOfSomebodyElse { return }
    }
    guard let window, try await isManipulatedWithMouse(window) else {
        scheduleCancellableCompleteRefreshSession(event, scope: .app(pid))
        return
    }
    FocusBorderController.shared.hideForMouseDrag()
    withMouse(window)
}
