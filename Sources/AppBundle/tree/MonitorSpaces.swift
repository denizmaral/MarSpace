import AppKit
import Common

/// What a monitor shows: its desktop, or the Space of a window in macOS fullscreen. Such a window has a Space of its own:
/// its workspace is the visible workspace of the monitor while the Space is shown, but the desktop isn't. The pinned
/// windows stay on the desktop with their workspace (see ``Workspace/movePinnedWindowsToVisibleWorkspaces()``)
enum MonitorSpace: Equatable {
    case desktop
    case macosFullscreen(of: Workspace)

    /// macOS doesn't tell which Space a monitor shows, the focus does: a window in macOS fullscreen has it, or a dialog that belongs to that window, and
    /// its Space is shown
    @MainActor init(of focus: LiveFocus) {
        let window = focus.windowOrNil.map { $0.dialogWindow ?? $0 }
        self = window?.parent is MacosFullscreenWindowsContainer ? .macosFullscreen(of: focus.workspace) : .desktop
    }
}

extension MonitorInfo {
    /// The monitor of the focus shows what the focus shows. Another monitor shows what it showed when the focus left it
    /// (see ``setFocus(to:)``), until MarSpace shows another workspace there
    @MainActor var space: MonitorSpace {
        let focus = globalFocus
        return focus.workspace.workspaceMonitorInfo.position == position
            ? MonitorSpace(of: focus)
            : toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().spaceWhenTheFocusLeft
    }

    /// See ``DesktopState``
    @MainActor var desktop: DesktopState {
        if space != .desktop { return .covered }
        return areTheWindowsKnown && areTheTilesOnAHiddenSpace ? .withoutItsWindows : .shown
    }

    /// Every tile, of the workspaces that aren't shown too: those wait in a corner of the desktop, which is shown. One that the user keeps on another Space
    /// says nothing. Not the floating windows: a dialog can be over a window in fullscreen
    @MainActor private var areTheTilesOnAHiddenSpace: Bool {
        var isOneHidden = false
        for workspace in Workspace.all where workspace.workspaceMonitorInfo.position == position {
            for tile in workspace.rootTilingContainer.allLeafWindowsRecursive {
                if tile.lifeStatus == .alive { return false }
                if tile.lifeStatus == .onHiddenSpace { isOneHidden = true }
            }
        }
        return isOneHidden
    }
}

/// Whether the mouse can be over the windows of the desktop
enum DesktopState {
    case shown
    /// By the Space of a window in macOS fullscreen, see ``MonitorSpace``
    case covered
    /// The focus says that the desktop is shown, and its windows aren't there: another Space is shown whose window MarSpace doesn't know (a video in
    /// fullscreen), or the desktop is being shown again. The focus is back before the windows are
    case withoutItsWindows
}
