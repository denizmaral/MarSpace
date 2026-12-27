import Common
import Darwin

/// The focus after a window closed (see ``MacWindow/garbageCollect(skipClosedWindowsCache:_:)``) or was minimized
/// (`normalizeLayoutReason`).
///
/// A window that leaves moves the focus of macOS only if its app has the focus: macOS moves it within the app (to its next
/// window, maybe on another workspace, or nowhere: the app stays active without a window), or to another app if the app
/// quit with the window. Then the focus goes back to the workspace of the window, and macOS gets the focus of that
/// workspace (AeroSpace issue #65: an app left active without a window). The focus moved to another workspace at most a
/// second ago may have been moved by the window that left too (AeroSpace issue #1089). That is enough for one that is
/// minimized: macOS tells of the new focus and of the window in the Dock within 1 ms (4 times on macOS 27.2 on 2026-12-27),
/// both half a second after it was asked.
///
/// Otherwise the focus stays where it is:
/// - another app is frontmost while the app of the window runs on: the user or an app activated it (cmd-tab, the
///   Dock, an app that closes its window and activates another app). A screen sharing app activated a browser and closed
///   its window: MarSpace went back to the previous workspace and activated Finder there, twice during a presentation
/// - an app that didn't have the focus quit: the focus stays with the app that has it. Another app quit in the background:
///   MarSpace activated Finder on the workspace of its window, during the same presentation
/// - Parameter parent: where the window was
/// - Parameter pid: of its app
/// - Parameter nativeFocus: the focus of macOS when the session began
@MainActor
func moveFocusAfterItsWindowLeft(
    _ parent: NonLeafTreeNodeObject, _ pid: pid_t, isAppRunning: Bool, frontmost: FrontmostHistory, _ nativeFocus: NativeFocus,
) {
    guard let workspace = parent.nodeWorkspace else { return }
    // Its app quit with the window: the app that had the focus passed it on right now
    let mayHaveMovedTheFocus = frontmost.pid == pid ||
        !isAppRunning && frontmost.passedTheFocusOn(pid, within: MacosFocus.longestHandover)
    let isOnFocusedWorkspace = workspace == globalFocus.workspace
    let isOnWorkspaceJustLeft = workspace == prevFocusedWorkspace && prevFocusedWorkspaceDate.distance(to: .now) < 1
    guard isOnFocusedWorkspace || isOnWorkspaceJustLeft && mayHaveMovedTheFocus else { return }
    switch parent.cases {
        case .tilingContainer, .floatingWindowsContainer, .macosHiddenAppsWindowsContainer, .macosFullscreenWindowsContainer:
            let next = workspace.toLiveFocus()
            _ = setFocus(to: next)
            if mayHaveMovedTheFocus, let window = next.windowOrNil, nativeFocus.hasToGo(to: window, afterAWindowOf: pid) { window.nativeFocus() }
        case .macosPopupWindowsContainer, // Don't switch back on popup destruction
             .workspace, // Workspace is invalid parent for windows
             .monitor, // Monitor is invalid parent for windows
             .workspacesContainer, // WorkspacesContainer is invalid parent for windows
             .macosMinimizedWindowsContainer: // Don't switch back on minimized windows destruction
            break
    }
}

extension NativeFocus {
    /// - Parameter pid: the app of the window that left
    @MainActor
    fileprivate func hasToGo(to window: Window, afterAWindowOf pid: pid_t) -> Bool {
        switch self {
            // Also to a window of the same app: the keys went to the one on the other workspace, in its corner of the screen
            case .window(let focused) where !(focused.parent is MacosPopupWindowsContainer): focused != window
            // The app has its focus in something that is no window for MarSpace: "Apple Reminders popup", AeroSpace issue #201. It isn't taken from it
            case .window, .noWindow: window.app.pid != pid
            case .notAsked: false
        }
    }
}

/// The process exists. An app that just quit can still be running for `NSRunningApplication`: its termination and the
/// activation of the next app are separate notifications (see
/// ``moveFocusAfterItsWindowLeft(_:_:isAppRunning:frontmost:_:)``)
func isProcessAlive(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}
