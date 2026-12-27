import Common
import Darwin

/// A window that closed, or that was minimized
struct WindowThatLeft {
    let id: OpaqueWindowId
    let pid: pid_t
    /// Where it was
    let parent: NonLeafTreeNodeObject

    /// The focus isn't moved when a popup goes, or a window that was in the Dock already
    fileprivate var wasOnItsWorkspace: Bool {
        switch parent.cases {
            case .tilingContainer, .floatingWindowsContainer, .macosHiddenAppsWindowsContainer, .macosFullscreenWindowsContainer: true
            case .macosPopupWindowsContainer, .macosMinimizedWindowsContainer: false
            case .workspace, .monitor, .workspacesContainer: false // Invalid parents for windows
        }
    }

    /// macOS took the focus from this very window to another workspace, just now.
    ///
    /// A click on a window there is macOS too (``WorkspaceThatLostTheFocus/isByMacOs``): who minimizes a window and, before it's in the Dock (half a second), clicks
    /// a window of the same app on another monitor is brought back. macOS reports its own choice and the one of the user alike
    @MainActor
    fileprivate var lostTheFocusToAnotherWorkspace: Bool {
        guard let last = lastWorkspaceThatLostTheFocus else { return false }
        return last.isByMacOs && last.windowId == id && last.name == parent.nodeWorkspace?.name && last.at.duration(to: .now) < MacosFocus.longestHandover
    }
}

/// The focus after a window closed (see ``MacWindow/garbageCollect(skipClosedWindowsCache:_:)``) or was minimized
/// (`normalizeLayoutReason`).
///
/// A window that leaves moves the focus of macOS only if its app has the focus: macOS moves it within the app (to its next
/// window, maybe on another workspace, or nowhere: the app stays active without a window), or to another app if the app
/// quit with the window. Then macOS gets the focus of MarSpace (AeroSpace issue #65: an app left active without a window):
/// - on the workspace of the window, that is the window that has it there. It's the next one only if the window that left had it. Often it's where
///   macOS went too, and nothing is to be done
/// - from another workspace, the focus comes back if macOS took it from the window that left (AeroSpace issue #1089). Not if the user went there with a
///   command: a window is minimized only half a second after it was asked, and one that is closed can ask back first. macOS tells of the new focus and of the window that
///   left at the same moment (within 1 ms when it's minimized, measured on macOS 27.2 on 2026-12-27), so what it did longer ago wasn't because of the window
///
/// Otherwise the focus of macOS stays where it is, and the one of MarSpace on its workspace:
/// - another app is frontmost while the app of the window runs on: the user or an app activated it (cmd-tab, the
///   Dock, an app that closes its window and activates another app). A screen sharing app activated a browser and closed
///   its window: MarSpace went back to the previous workspace and activated Finder there, twice during a presentation
/// - an app that didn't have the focus quit: the focus stays with the app that has it. Another app quit in the background:
///   MarSpace activated Finder on the workspace of its window, during the same presentation
/// - Parameter nativeFocus: the focus of macOS when the session began
@MainActor
func moveFocusAfterItsWindowLeft(_ left: WindowThatLeft, isAppRunning: Bool, frontmost: FrontmostHistory, _ nativeFocus: NativeFocus) {
    // Its app quit with the window: the app that had the focus passed it on right now
    let mayHaveMovedTheFocus = frontmost.pid == left.pid || !isAppRunning && frontmost.passedTheFocusOn(left.pid, within: MacosFocus.longestHandover)
    guard left.wasOnItsWorkspace, let workspace = left.parent.nodeWorkspace else { return }
    let next: LiveFocus
    if workspace == globalFocus.workspace {
        next = globalFocus // The window that was used last, if the one that left had the focus. Whoever is in front: else the next window that opens there had it
    } else if mayHaveMovedTheFocus, left.lostTheFocusToAnotherWorkspace {
        next = workspace.toLiveFocus()
    } else {
        return
    }
    _ = setFocus(to: next)
    if mayHaveMovedTheFocus, let window = next.windowOrNil, nativeFocus.hasToGo(to: window, afterAWindowOf: left.pid) { window.nativeFocus() }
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
/// ``moveFocusAfterItsWindowLeft(_:isAppRunning:frontmost:_:)``)
func isProcessAlive(_ pid: pid_t) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}
