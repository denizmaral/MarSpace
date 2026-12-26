import AppKit
import Common

/// macOS gets the focus of MarSpace, at the end of a session. The last session wins: what an earlier one asked macOS for and what is still
/// under way doesn't count anymore.
///
/// An empty workspace has no window that could get the keyboard. macOS leaves it with the window that has it, on another workspace: the keys
/// go there, mostly to a window that is hidden, and the way back to it doesn't work. For macOS its app is in front already, so choosing it in
/// the Dock or with cmd-tab changes nothing that a session could notice. So MarSpace takes the keyboard, without a window. The next app that
/// gets it is a change, and the focus follows it. A window that opens on the empty workspace gets the keyboard from MarSpace: its app may
/// not come to the front by itself (`open -g`).
///
/// - Parameter isFocusOfMarSpace: the session moved the focus to a window, and macOS doesn't know. Else the focus came from macOS
/// - Parameter nativeFocus: the focus of macOS when the session began
@MainActor
func giveMacosTheFocus(isFocusOfMarSpace: Bool, _ nativeFocus: NativeFocus) {
    switch globalFocus.asLeaf {
        case .window(let window):
            endTakeover()
            // A window that comes to the front in a moment isn't there yet
            let isKeyboardForNobody = MarSpaceInFront.now.isWithoutAWindow && !macosFocus.isUnderWay(window.windowId)
            if isFocusOfMarSpace || isKeyboardForNobody { window.nativeFocus() }
        case .emptyWorkspace(let workspace):
            MacApp.cancelNativeFocus()
            let nativeFocused: Window
            switch nativeFocus {
                case .window(let window) where isInFront(window.app) && window.hasTheKeyboardInsteadOf(workspace): nativeFocused = window
                case .window, .noWindow:
                    endTakeover()
                    return
                case .notAsked: return // The next session that asks sees how a takeover ended
            }
            let what = "the keyboard from window \(nativeFocused.windowId): workspace \(workspace.name) is empty"
            switch macosFocus.takeOver(from: nativeFocused.windowId) {
                case .asked: focusLogger.notice("takes \(what, privacy: .public)")
                case .askedAgain: break
                case .refused: focusLogger.error("macOS doesn't let MarSpace take \(what, privacy: .public)")
            }
            if !takeTheKeyboard() { focusLogger.error("the accessibility API doesn't take \(what, privacy: .public)") }
    }
}

/// The log has every end: macOS doesn't tell that it refused, and the user may have chosen another app meanwhile
@MainActor
private func endTakeover() {
    guard let duration = macosFocus.endTakeover() else { return }
    if MarSpaceInFront.now.isInFront {
        focusLogger.info("has the keyboard: ms=\(duration.milliseconds, privacy: .public)")
    } else {
        let inFront = isUnitTest ? nil : RunningApps.frontmost?.nsApp.localizedName
        focusLogger.notice("didn't get the keyboard: ms=\(duration.milliseconds, privacy: .public), in front: \(inFront ?? "unknown", privacy: .public)")
    }
}

extension Window {
    /// It's on another workspace than the empty one. Not a window in macOS fullscreen on the same monitor, or a dialog over it: that Space is what the monitor still shows
    @MainActor
    fileprivate func hasTheKeyboardInsteadOf(_ empty: Workspace) -> Bool {
        guard let workspace = nodeWorkspace, workspace != empty else { return false }
        return !isOnTheSpaceOfMacosFullscreen || workspace.workspaceMonitorInfo.position != empty.workspaceMonitorInfo.position
    }
}

/// With the accessibility permission, which MarSpace has. macOS refuses an app that activates itself while another one is in front, unless one of its own
/// windows has the keyboard (the panel). Tried on macOS 27.2 on 2026-12-25, twice each: `NSRunningApplication.current.activate(options:)` and
/// `NSApp.activate()` did nothing without such a window, and this one was in front after 5 and 6 ms.
///
/// This accessibility request goes to MarSpace itself. It stays on the main actor: the ones that crashed were sent from the thread of an app
/// (see ``MacApp/getOrRegister(_:)``), and macOS answers a request to the own process in that process. The trial sent it from the main thread too
/// - Returns: false: the accessibility API reported an error. true doesn't say that macOS does it
@MainActor
private func takeTheKeyboard() -> Bool {
    if isUnitTest {
        appForTests = nil // What `focusedApp` says while MarSpace is in front
        return true
    }
    return serverArgs.options.isReadOnly || AXUIElementCreateApplication(myPid).set(Ax.frontmostAttr, true)
}

/// The keys are for nobody while MarSpace is in front without a window. Its menu would take them, and ⌘Q quit MarSpace
/// - Returns: nil: the event goes nowhere
@MainActor
func keyForMarSpace(_ event: NSEvent, _ marSpace: MarSpaceInFront) -> NSEvent? { marSpace.isWithoutAWindow ? nil : event }
