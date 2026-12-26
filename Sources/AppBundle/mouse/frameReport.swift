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
    // Its calls and its duration are a line of the perf log. A drag reports many times a second: the memory footprint in the line takes half
    // a microsecond (measured on macOS 27.2)
    let cost = SessionAxCost(.frameReport)
    let (nativeWindowId, frame) = AxStats.$session.withValue(cost) { (ax.containingNativeWindowId(), axRect(of: ax)) }
    cost.sessionDidFinish()
    let duration = ContinuousClock.now - start
    let pid = ax.pid
    let event = RefreshSessionEvent.ax(notif as String)
    if duration > slowFrameReport {
        perfLogger.error("slow answer to where a window is: pid=\(pid ?? 0, privacy: .public) \(event, privacy: .public) ms=\(duration.milliseconds, privacy: .public) axReads=\(cost.counters.reads, privacy: .public)")
    }
    Task.startUnstructured { @MainActor in
        FocusBorderController.shared.stackingMayHaveChanged()
        guard let token: RunSessionGuard = .isServerEnabled else { return }
        let window = nativeWindowId.flatMap { id in pid.flatMap { Window.get(byNativeId: id, pid: $0) } }
        try await followFrameReport(of: window, pid: pid, at: frame, event) { withMouse($0, event, token) }
    }
}

/// While an edge of a window is dragged, the tiles next to it follow the reports, and this answer is the first thing that they wait for:
/// from about a tenth of a second on, they follow visibly late (like the columns, `slowSidewaysSwipeAnswer`). The question is two round trips
/// to the app. Read-only sessions with three took 0 to 2 ms (recorded on 2026-11-27, 2026-11-28 and 2026-12-15), so a slower app is busy
private let slowFrameReport: Duration = .milliseconds(100)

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
