import AppKit
import Common

/// What a monitor shows: its desktop, or the Space of a window in macOS fullscreen. Such a window has a Space of its own:
/// its workspace is the visible workspace of the monitor while the Space is shown, but the desktop isn't. The pinned
/// windows stay on the desktop with their workspace (see ``Workspace/movePinnedWindowsToVisibleWorkspaces()``)
enum MonitorSpace: Equatable {
    case desktop
    case macosFullscreen(of: Workspace)

    /// macOS doesn't tell which Space a monitor shows, the focus does
    @MainActor init(of focus: LiveFocus) {
        self = focus.windowOrNil?.isOnTheSpaceOfMacosFullscreen == true ? .macosFullscreen(of: focus.workspace) : .desktop
    }
}

extension Window {
    /// It's in macOS fullscreen, or it's a dialog over its window that is. With the focus, that Space is shown.
    ///
    /// A dialog can be somewhere else than its window: on the desktop of another monitor, or on this one while the Space of its window isn't shown.
    /// That window isn't alive then, and `dialogWindow` tells only those that are
    @MainActor var isOnTheSpaceOfMacosFullscreen: Bool {
        if parent is MacosFullscreenWindowsContainer { return true }
        guard let window = dialogWindow, window.parent is MacosFullscreenWindowsContainer else { return false }
        return window.nodeWorkspace?.workspaceMonitorInfo.position == nodeWorkspace?.workspaceMonitorInfo.position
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
    /// says nothing while there are others. Where all are kept there it looks like a Space that is about to go, and it lasts: nobody may wait for its end.
    /// Not the floating windows: a dialog can be over a window in fullscreen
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
