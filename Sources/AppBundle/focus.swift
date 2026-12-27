import AppKit
import Common

enum EffectiveLeaf {
    case window(Window)
    case emptyWorkspace(Workspace)
}
extension LiveFocus {
    var asLeaf: EffectiveLeaf {
        if let windowOrNil { .window(windowOrNil) } else { .emptyWorkspace(workspace) }
    }
}

/// This object should be only passed around but never memorized
/// Alternative name: ResolvedFocus
struct LiveFocus: AeroAny, Equatable {
    let windowOrNil: Window?
    var workspace: Workspace

    @MainActor fileprivate var frozen: FrozenFocus {
        return FrozenFocus(
            windowId: windowOrNil?.windowId,
            workspaceName: workspace.name,
            monitor: workspace.nodeMonitor.orDie(),
        )
    }
}

/// "old", "captured", "frozen in time" Focus
/// It's safe to keep a hard reference to this object.
/// Unlike in LiveFocus, information inside FrozenFocus isn't guaranteed to be self-consistent.
/// window - workspace - monitor relation could change since the moment object was created
private struct FrozenFocus: AeroAny, Equatable {
    let windowId: OpaqueWindowId?
    let workspaceName: String
    // The monitor is not part of the focus. We keep it here only for 'on-focused-monitor-changed' to work. The node stays the same
    // when the displays are arranged anew (see MonitorNodes). Its number and its position don't: a monitor joined on the left, or the one there got
    // another resolution, and the focus is where it was
    let monitor: Monitor

    @MainActor var live: LiveFocus { // Important: don't access focus.monitor here. The monitor is not part of the focus. Always prefer workspace
        let window: Window? = windowId.flatMap { Window.get(byId: $0) }
        let workspace = Workspace.get(byName: workspaceName)

        let workspaceFocus = workspace.toLiveFocus()
        let windowFocus = window?.toLiveFocusOrNil() ?? workspaceFocus

        return workspaceFocus.workspace != windowFocus.workspace
            ? workspaceFocus // If window and workspace become separated prefer workspace
            : windowFocus
    }
}

@MainActor private var _focus: FrozenFocus = {
    let monitor = mainMonitorInfo
    return FrozenFocus(windowId: nil, workspaceName: monitor.visibleWorkspace.name, monitor: monitor.toMonitorOrRearrangeMonitors())
}()

/// Runs `change` and takes back what it does to the focus, see `tryOut`
@MainActor func keepingTheFocus<T>(_ change: () -> T) -> T {
    let focus = _focus
    defer { _focus = focus }
    return change()
}

/// Global focus.
/// Commands must be cautious about accessing this property directly. There are legitimate cases.
/// But, in general, commands must firstly check --window-id, --workspace, AEROSPACE_WINDOW_ID env and
/// AEROSPACE_WORKSPACE env before accessing the global focus.
@MainActor var globalFocus: LiveFocus { _focus.live }

@MainActor func setFocus(to newFocus: LiveFocus) -> Bool {
    if _focus == newFocus.frozen { return true }
    let oldFocus = globalFocus
    // Normalize mruWindow when focus away from a workspace
    if oldFocus.workspace != newFocus.workspace {
        oldFocus.windowOrNil?.markAsMostRecentChild()
    }

    let oldMonitor = oldFocus.workspace.workspaceMonitorInfo
    if oldMonitor.position != newFocus.workspace.workspaceMonitorInfo.position {
        // It shows what the focus showed there, see MonitorInfo.space
        oldMonitor.toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().spaceWhenTheFocusLeft = MonitorSpace(of: oldFocus)
    }
    _focus = newFocus.frozen
    let status = newFocus.workspace.workspaceMonitorInfo.setVisibleWorkspace(newFocus.workspace)

    newFocus.windowOrNil?.markAsMostRecentChild()
    return status
}
extension Window {
    @MainActor func focusWindow() -> Bool {
        if let focus = toLiveFocusOrNil() {
            return setFocus(to: focus)
        } else {
            // todo We should also exit-native-hidden/unminimize[/exit-native-fullscreen?] window
            //      and retry to focus the window. Otherwise, it's not possible to focus minimized/hidden windows
            return false
        }
    }

    @MainActor func toLiveFocusOrNil() -> LiveFocus? { visualWorkspace.map { LiveFocus(windowOrNil: self, workspace: $0) } }
}
extension Workspace {
    @MainActor func focusWorkspace() -> Bool { setFocus(to: toLiveFocus()) }

    func toLiveFocus() -> LiveFocus {
        LiveFocus(windowOrNil: mostRecentWindowRecursive, workspace: self) // nil: emptyWorkspace
    }
}

@MainActor private var _lastKnownFocus: FrozenFocus = _focus
/// `_lastKnownFocus` was on the Space of a window in macOS fullscreen as of the last check: that one was shown, not the workspaces.
/// Noted then, because the window may be gone when the focus leaves it (its app quit)
@MainActor private var wasLastKnownFocusInMacosFullscreen = false

/// Focus changes that focus-follows-mouse didn't make: the keyboard, commands, cmd-tab, clicks, an app that takes the focus
/// (e.g. it was just launched). A check of the window under the mouse that started before one of them doesn't focus
/// anything, the later action wins (see FocusFollowsMouseTracker)
@MainActor private(set) var focusChangesByOtherMeans: UInt = 0

/// macOS focused another window than MarSpace: counted even in a session of focus-follows-mouse, which takes over the macOS
/// focus before it focuses the window under the mouse
@MainActor func countFocusChangeByMacOs() {
    focusChangesByOtherMeans &+= 1
    hasMacOsMovedTheFocus = true
}

/// The last tile of each workspace (by name) that got the focus because the mouse went into it, since the user did anything else. Hovering doesn't move the
/// columns of a scrolling workspace: the layout of a session that comes along would do it at a moment that nobody chose, and the mouse would be over another
/// column. The window and not only that there was one: another one can get the focus without the user (this one was closed). Only the last one: the focus
/// can also go back to one that was hovered before. By workspace: the mouse goes on to another monitor
@MainActor private var tilesFocusedByTheMouse: [String: OpaqueWindowId] = [:]
/// The last window that got the focus because the mouse went into it, of any kind. While it has the focus, the mouse is what put it there, and
/// `tilesFocusedByTheMouse` are the tiles that the mouse left on its way
@MainActor private var windowFocusedByTheMouse: OpaqueWindowId? = nil

/// The mouse went into the window, and the window gets the focus. A floating one says nothing of the columns behind it
@MainActor func theMouseFocuses(_ window: Window) {
    windowFocusedByTheMouse = window.windowId
    guard !window.isFloating, let workspace = window.nodeWorkspace else { return }
    tilesFocusedByTheMouse[workspace.name] = window.windowId
}

/// The user clicked, pressed a shortcut or ran a command, or the focus went elsewhere: the columns show the focused one from now on. A click says it itself,
/// before it asks for a session: its session can be one with that of an app, which knows nothing of the click
@MainActor func theUserDidMoreThanMovingTheMouse() { tilesFocusedByTheMouse = [:] }

extension Window {
    /// The user only moved the mouse into it, see ``theMouseFocuses(_:)``. Not if the focus fell back to it, or to any other window, because the one that
    /// the mouse went on to was closed: a session finds that after its check of the focus (``checkOnFocusChangedCallbacks_nonCancellable()``)
    @MainActor var isHoveredOnly: Bool {
        guard let workspace = nodeWorkspace, tilesFocusedByTheMouse[workspace.name] == windowId else { return false }
        return globalFocus.windowOrNil?.windowId == windowFocusedByTheMouse
    }
}

/// macOS moved the focus since the last check (``checkOnFocusChangedCallbacks_nonCancellable()``), not a command of MarSpace
@MainActor private var hasMacOsMovedTheFocus = false

/// The focus went from this workspace to another one
struct WorkspaceThatLostTheFocus {
    let name: String
    /// The window that had the focus there
    let windowId: OpaqueWindowId?
    /// macOS took the focus away (an app, or a click), not a command of MarSpace
    let isByMacOs: Bool
    let at: ContinuousClock.Instant
}
@MainActor var lastWorkspaceThatLostTheFocus: WorkspaceThatLostTheFocus? = nil
// Used by workspace-back-and-forth
@MainActor var prevFocusedWorkspace: Workspace? { lastWorkspaceThatLostTheFocus.map { Workspace.get(byName: $0.name) } }

// Used by focus-back-and-forth
@MainActor private var _prevFocus: FrozenFocus? = nil
@MainActor var prevFocus: LiveFocus? { _prevFocus?.live.takeIf { $0 != globalFocus } }

@MainActor private var onFocusChangedRecursionGuard = false
// Should be called in refreshSession
@MainActor func checkOnFocusChangedCallbacks_nonCancellable() async {
    if refreshSessionEvent?.isStartup == true {
        return
    }
    let focus = globalFocus
    let frozenFocus = focus.frozen
    var hasFocusChanged = false
    var hasFocusedWorkspaceChanged = false
    var hasFocusedMonitorChanged = false
    let isFocusMovedByMacOs = hasMacOsMovedTheFocus
    hasMacOsMovedTheFocus = false
    if frozenFocus != _lastKnownFocus {
        _prevFocus = _lastKnownFocus
        hasFocusChanged = true
        let isOfTheMouse = refreshSessionEvent?.isFocusFollowsMouse == true
        if !isOfTheMouse { focusChangesByOtherMeans &+= 1 }
        // A session of the mouse can also find that macOS has moved the focus
        if !isOfTheMouse || isFocusMovedByMacOs { theUserDidMoreThanMovingTheMouse() }
    }
    if frozenFocus.workspaceName != _lastKnownFocus.workspaceName {
        lastWorkspaceThatLostTheFocus = WorkspaceThatLostTheFocus(
            name: _lastKnownFocus.workspaceName, windowId: _lastKnownFocus.windowId, isByMacOs: isFocusMovedByMacOs, at: .now,
        )
        hasFocusedWorkspaceChanged = true
        let isWindowComingBack = focus.windowOrNil?.lifeStatus == .onHiddenSpace && focus.workspace.workspaceMonitorInfo.desktop == .withoutItsWindows
        let isBackFromAnotherSpace = wasLastKnownFocusInMacosFullscreen || isWindowComingBack
        if isBackFromAnotherSpace && isFocusMovedByMacOs {
            // The focus comes back from a window in macOS fullscreen, which may belong to another workspace: its Space was
            // shown (a swipe to it and back). The mouse was over that window, the one under it now is another window
            // like one that it enters. Taken as it is, it wasn't focused until the mouse left it or a click.
            // The same where MarSpace doesn't know the window in fullscreen (a video): the windows of the desktop aren't back yet, after their focus,
            // and neither is the one that has it.
            // Not when a command of MarSpace left the window (a workspace shortcut): the keyboard chose the window, the
            // one under the resting mouse is taken as it is, like after any workspace switch with the keyboard
            focusLogger.info("ffm keeps what it knows: the focus comes back from a window in macOS fullscreen")
        } else {
            resetFocusFollowsMouse(because: "another workspace is shown") // Other windows under the mouse, the mouse didn't move
        }
    }
    if frozenFocus.monitor != _lastKnownFocus.monitor {
        hasFocusedMonitorChanged = true
    }
    _lastKnownFocus = frozenFocus
    wasLastKnownFocusInMacosFullscreen = MonitorSpace(of: focus) != .desktop

    if onFocusChangedRecursionGuard { return }
    onFocusChangedRecursionGuard = true
    defer { onFocusChangedRecursionGuard = false }
    if hasFocusChanged {
        _ = await onFocusChanged(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, focus)
    }
    if let left = lastWorkspaceThatLostTheFocus, hasFocusedWorkspaceChanged {
        onWorkspaceChanged(left.name, frozenFocus.workspaceName)
    }
    if hasFocusedMonitorChanged {
        _ = await onFocusedMonitorChanged(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, focus)
    }
}

@MainActor func onFocusedMonitorChanged(_ env: CmdEnv, _ io: CmdIo, _ focus: LiveFocus) async -> Int32ExitCode {
    broadcastEvent(.focusedMonitorChanged(
        workspace: focus.workspace.name,
        monitorId_oneBased: focus.workspace.workspaceMonitorInfo.monitorId_oneBased ?? 0,
    ))
    return await config.onFocusedMonitorChanged.run(env.withFocus(focus), io)
}

@MainActor func onFocusChanged(_ env: CmdEnv, _ io: CmdIo, _ focus: LiveFocus) async -> Int32ExitCode {
    broadcastEvent(.focusChanged(
        windowId: focus.windowOrNil?.windowId,
        workspace: focus.workspace.name,
    ))
    return await config.onFocusChanged.run(env.withFocus(focus), io)
}

@MainActor private func onWorkspaceChanged(_ oldWorkspace: String, _ newWorkspace: String) {
    broadcastEvent(.workspaceChanged(
        workspace: newWorkspace,
        prevWorkspace: oldWorkspace,
    ))
}
