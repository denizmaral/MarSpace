import AppKit
import Common

@MainActor
var appForTests: (any AbstractApp)? = nil

@MainActor
private func focusedApp(_ cm: CancellationMode) async throws -> (any AbstractApp)? {
    if isUnitTest {
        return appForTests
    } else {
        check(appForTests == nil)
        return switch RunningApps.frontmost {
            case let frontmost?: try await MacApp.registerWithinDeadline(frontmost, cm)
            case nil: nil
        }
    }
}

/// Which app is in front, and which one was before
@MainActor
var frontmostHistory: FrontmostHistory { isUnitTest ? FrontmostHistory(pid: appForTests?.pid) : RunningApps.frontmostHistory }

/// Now, not when the session began: the user may have chosen another app meanwhile. Asks nobody
@MainActor
func isInFront(_ app: any AbstractApp) -> Bool {
    isUnitTest ? appForTests === app : RunningApps.frontmost?.pid == app.pid
}

/// Whether MarSpace has the keyboard, and what for
struct MarSpaceInFront {
    let isInFront: Bool
    let hasKeyWindow: Bool
    /// The window of MarSpace, also when it's in the Dock
    let isWindowOpen: Bool

    /// No window of MarSpace is there: the keys go nowhere
    var isWithoutAWindow: Bool { isInFront && !hasKeyWindow && !isWindowOpen }

    @MainActor static var now: Self {
        isUnitTest
            ? Self(isInFront: appForTests == nil, hasKeyWindow: false, isWindowOpen: false)
            : Self(isInFront: NSApp.isActive, hasKeyWindow: NSApp.keyWindow != nil, isWindowOpen: WindowController.shared.window != nil)
    }
}

/// What a session was told about the focus of macOS when it began. `MacosFocus` has what stays between the sessions
enum NativeFocus {
    case window(Window)
    /// Whichever app is in front, it has none that could be followed
    case noWindow
    /// The session only lays out: it says nothing about who has the keyboard
    case notAsked
}

@MainActor
func getNativeFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
    try await focusedApp(cm)?.getFocusedWindow(cm)
}
