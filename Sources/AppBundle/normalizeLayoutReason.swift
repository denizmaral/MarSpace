import AppKit

/// The last time when the native state of the windows of invisible workspaces was checked. See normalizeLayoutReason
@MainActor var lastInvisibleWindowsNativeStateCheck: ContinuousClock.Instant? = nil

/// - Parameter pids: the apps of the session, nil: every app (see `RefreshScope.readsNativeState`)
/// - Parameter missed: the changes of the apps that the session wasn't asked for (see `FullSweeps`)
/// - Parameter nativeFocus: the focus of macOS when the session began
@MainActor func normalizeLayoutReason(_ pids: Set<pid_t>? = nil, missed: MissedChanges, _ nativeFocus: NativeFocus) async throws {
    // Windows of invisible workspaces are hidden in the corner of the screen, their native state rarely changes. Saves
    // a round trip per window per refresh session (see nativeState(of:)). They are checked:
    // - when AX notifies about a native state change (e.g. "Minimize All"), see refreshObs, or AeroSpace changes it
    // - when they are already in a native macOS state (the user can leave it)
    // - at most every 5 seconds, as a safety net
    // The timestamp is recorded before the checks: sessions are often canceled by newer events, a timestamp recorded
    // after the checks would never be recorded during bursts of events. Notified windows are checked anyway
    let now = ContinuousClock.now
    // A session of some apps doesn't check the windows of invisible workspaces: the next one of every app does
    let checkInvisible = pids == nil && (lastInvisibleWindowsNativeStateCheck.map { now - $0 >= .seconds(5) } ?? true)
    if checkInvisible { lastInvisibleWindowsNativeStateCheck = now }
    var read = 0
    defer { AxStats.session?.recordNativeStateReads(read) }
    for workspace in Workspace.all {
        let isVisible = workspace.isVisible
        let windows = workspace.allLeafWindowsRecursive.filter {
            RefreshScope.readsNativeState(
                of: $0.app.pid,
                in: pids,
                isWorkspaceVisible: isVisible,
                checksInvisible: checkInvisible,
                isInNativeState: $0.layoutReason != .standard,
                isCheckRequested: $0.isNativeStateCheckRequested,
            )
        }
        if windows.isEmpty { continue }
        read += windows.count
        // Clear the requests before the AX reads: a notification during the reads requests a new check
        let requested = windows.filter(\.isNativeStateCheckRequested)
        for window in requested { window.isNativeStateCheckRequested = false }
        do {
            try await _normalizeLayoutReason(workspace: workspace, windows: windows, missed: missed, nativeFocus)
        } catch {
            for window in requested { window.isNativeStateCheckRequested = true } // Not checked, e.g. the session is canceled
            throw error
        }
    }
    let minimized = macosMinimizedWindowsContainer.children.filterIsInstance(of: Window.self)
    read += minimized.count
    try await _normalizeLayoutReason(workspace: globalFocus.workspace, windows: minimized, missed: missed, nativeFocus)
    try await validateStillPopups(pids)
}

@MainActor private var popupRecheckTask: Task<(), any Error>? = nil

/// Some apps create windows that look like popups for a moment (e.g. a new Terminal window doesn't have its buttons
/// and the standard subrole yet), and a window whose app didn't answer is taken for one (``typeOfNewWindow(_:wasFloating:)``).
/// validateStillPopups runs in every complete refresh session, but nothing triggers the next session until the user interacts
/// with something, so the window stays untiled. Recheck shortly after
@MainActor func schedulePopupRecheck() {
    popupRecheckTask?.cancel() // Restart. Every new popup gets the whole schedule
    popupRecheckTask = Task.startUnstructured { @MainActor in
        for delay: Duration in [.milliseconds(300), .milliseconds(1200)] {
            try await Task.sleep(for: delay)
            if macosPopupWindowsContainer.children.isEmpty { return }
            scheduleCancellableCompleteRefreshSession(.popupRecheck)
        }
    }
}

/// - Parameter pids: the apps of the session, nil: every app
@MainActor private func validateStillPopups(_ pids: Set<pid_t>?) async throws {
    for popup in macosPopupWindowsContainer.children.filterIsInstance(of: MacWindow.self) {
        if let pids, !pids.contains(popup.macApp.pid) { continue }
        let windowLevel = try await popup.getWindowLevel(.cancellable)
        if let recognized = try await popup.macApp.askPopup(popup.windowId, windowLevel, .cancellable) {
            windowsLogger.notice("popup \(popup.windowId, privacy: .public) is a \(recognized.type.rawValue, privacy: .public) now")
            await popup.placeAsNewWindow(recognized)
        }
    }
}

@MainActor private func _normalizeLayoutReason(workspace: Workspace, windows: [Window], missed: MissedChanges, _ nativeFocus: NativeFocus) async throws {
    let states = try await windows.mapConcurrently { try await $0.getMacosWindowNativeState(.cancellable) }
    var minimized: [WindowThatLeft] = []
    var broughtBack: (window: Window, askedAt: ContinuousClock.Instant)? = nil
    for (window, state) in zip(windows, states) {
        let isMacosFullscreen = state == .nativeFullscreen
        let isMacosMinimized = state == .nativeMinimized
        let isMacosWindowOfHiddenApp = !isMacosFullscreen && !isMacosMinimized &&
            !config.automaticallyUnhideMacosHiddenApps && window.macAppUnsafe.nsApp.isHidden
        // Away in a native state, but bound into the tiling tree or as floating by something that doesn't know about the
        // native states (e.g. the closed windows cache restored a layout of before the native state): the window is a
        // standard window where it is now. Otherwise a window still in the native state would never leave the tile again
        // (Brave stayed a tile in its fullscreen Space, with the focus border drawn over it)
        let isTilingOrFloating = switch window.windowParentCases {
            case .tilingContainer, .floatingWindowsContainer: true
            case .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer, .macosMinimizedWindowsContainer,
                 .macosPopupWindowsContainer, nil: false
        }
        if case .macos = window.layoutReason, isTilingOrFloating {
            window.layoutReason = .standard
            window.tilingSlot = nil // The place that it left for the native state: it has another one now
        }
        let wasStandard = window.layoutReason == .standard
        defer {
            if (window.layoutReason == .standard) != wasStandard {
                missed.note(window.app.pid, "window \(window.windowId) \(wasStandard ? "entered" : "left") a native state")
                // With the line of the request (see MacApp.askForNativeState), it tells how long macOS took
                windowsLogger.notice("window \(window.windowId, privacy: .public) is \(String(describing: state), privacy: .public) now")
            }
        }
        switch window.layoutReason {
            case .standard:
                guard let parent = window.windowParentCases else { continue }
                switch true {
                    case isMacosFullscreen:
                        window.enterMacosNativeState(workspace.macOsNativeFullscreenWindowsContainer, prevParentKind: parent.kind, adaptiveWeight: WEIGHT_DOESNT_MATTER)
                    case isMacosMinimized:
                        if let parent = window.parent { minimized.append(WindowThatLeft(id: window.windowId, pid: window.app.pid, parent: parent)) }
                        window.enterMacosNativeState(macosMinimizedWindowsContainer, prevParentKind: parent.kind, adaptiveWeight: 1)
                    case isMacosWindowOfHiddenApp:
                        window.enterMacosNativeState(workspace.macOsNativeHiddenAppsWindowsContainer, prevParentKind: parent.kind, adaptiveWeight: WEIGHT_DOESNT_MATTER)
                    default: break
                }
            case .macos(let prevParentKind):
                if !isMacosFullscreen && !isMacosMinimized && !isMacosWindowOfHiddenApp {
                    try await exitMacOsNativeUnconventionalState(window: window, prevParentKind: prevParentKind, workspace: workspace, .cancellable)
                    if let askedAt = window.askedToComeBackFromTheDockAt.take(), broughtBack.map({ $0.askedAt < askedAt }) ?? true { broughtBack = (window, askedAt) }
                }
        }
    }
    // Once all of them are in the Dock: the next window that gets the focus isn't one of them
    for left in minimized { moveFocusAfterItsWindowLeft(left, isAppRunning: true, frontmost: frontmostHistory, nativeFocus) }
    if let window = broughtBack?.window, window.focusWindow() { window.nativeFocus() }
}

@MainActor func exitMacOsNativeUnconventionalState(
    window: Window,
    prevParentKind: WindowParentCases.Kind,
    workspace: Workspace,
    _ cm: CancellationMode,
) async throws {
    window.layoutReason = .standard
    switch prevParentKind {
        case .floatingWindowsContainer:
            window.bindAsFloatingWindow(to: workspace)
        case .tilingContainer:
            // The same place as before the native state. A new place only if it's gone
            if !window.bindBackToTilingSlot(on: workspace) {
                try await window.relayoutWindow(on: workspace, cm, forceTile: true)
            }
        case .macosPopupWindowsContainer: // Since the window was minimized/fullscreened it was mistakenly detected as popup. Relayout the window
            try await window.relayoutWindow(on: workspace, cm)
        case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
            // From one state to another one. The window may still have its place in the tiling tree
            if !window.bindBackToTilingSlot(on: workspace) {
                try await window.relayoutWindow(on: workspace, cm)
            }
    }
}
