import AppKit
import Common

final class MacWindow: Window {
    let macApp: MacApp
    private var prevUnhiddenProportionalPositionInsideWorkspaceRect: CGPoint?

    @MainActor private init(
        _ id: OpaqueWindowId,
        _ actor: MacApp,
        lastFloatingSize: CGSize?,
        parent: NonLeafTreeNodeObject,
        adaptiveWeight: CGFloat,
        index: Int,
    ) {
        self.macApp = actor
        super.init(id: id, actor, lastFloatingSize: lastFloatingSize, parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static var allWindowsMap: [OpaqueWindowId: MacWindow] = [:]
    @MainActor static var allWindows: [MacWindow] { Array(allWindowsMap.values) }

    @MainActor
    @discardableResult
    static func getOrRegister(windowId: OpaqueWindowId, macApp: MacApp, lifeStatus: WindowLifeStatus = .alive) async throws -> MacWindow {
        if let existing = allWindowsMap[windowId] { return existing }
        let rect = try await macApp.getAxRect(windowId, .cancellable)
        // The window is known from the previous run (AeroSpace was restarted, or the window was invisible until now)
        let previousPlacement = WindowPlacementStore.previousPlacement(of: windowId, macApp)
        let workspace = previousPlacement.map { Workspace.get(byName: $0.workspace) }
            ?? (isStartup ? (rect?.center.monitorApproximation ?? mainMonitorInfo).visibleWorkspace : globalFocus.workspace)
        // A window that was tiling in the previous run is tiling again: the dialog heuristic may be wrong right now (the
        // subrole of a window of a hidden app or a minimized window is AXDialog, e.g. when AeroSpace restarts)
        let data = try await unbindAndGetBindingDataForNewWindow(
            windowId, macApp, workspace, window: nil, .cancellable, wasTiling: previousPlacement?.isFloating == false,
        )

        // atomic synchronous section
        if let existing = allWindowsMap[windowId] { return existing }
        macApp.refreshName() // The window rules and the events of the new window tell the name of the app
        let window = MacWindow(windowId, macApp, lastFloatingSize: rect?.size, parent: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        if let previousPlacement {
            WindowPlacementStore.markRestored(windowId, macApp)
            if previousPlacement.isFloating, window.parent is TilingContainer {
                window.bindAsFloatingWindow(to: workspace)
            }
            window.isPinned = previousPlacement.isPinned && window.isFloating
            window.isFloatedByWorkspaceLayout = previousPlacement.isFloatedByWorkspaceLayout && window.isFloating
            // Popped back into a tile, it's placed like a new window: its place in the tree is of the previous run
            window.poppedOut = window.isFloating ? previousPlacement.poppedOutOfTile.map { $0 ? .tile : .floating(nil) } : nil
        }
        window.lifeStatus = lifeStatus // Invisible windows (e.g. on other macOS Spaces) must not split other windows
        allWindowsMap[windowId] = window
        if case .macosPopupWindowsContainer = window.windowParentCases { schedulePopupRecheck() }
        let dwindleSplit = window.captureDwindleSplit()
        // E.g. the session is canceled, or the closed windows cache is restored. Later splits must not wait for it
        defer { dwindleSplit?.discard() }

        try await debugWindowsIfRecording(window, .cancellable)
        if try await !restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: window) {
            await runOnWindowDetected(ifConventional: window)
            // After the callbacks, because they may move the window to another workspace
            window.applyDwindleSplit(dwindleSplit)
        }
        return window
    }

    // var description: String {
    //     let description = [
    //         ("title", title),
    //         ("role", axWindow.get(Ax.roleAttr)),
    //         ("subrole", axWindow.get(Ax.subroleAttr)),
    //         ("identifier", axWindow.get(Ax.identifierAttr)),
    //         ("modal", axWindow.get(Ax.modalAttr).map { String($0) } ?? ""),
    //         ("windowId", String(windowId)),
    //     ].map { "\($0.0): '\(String(describing: $0.1))'" }.joined(separator: ", ")
    //     return "Window(\(description))"
    // }

    func isWindowHeuristic(_ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> Bool { // todo cache
        try await macApp.isWindowHeuristic(windowId, windowLevel, cm)
    }

    func isDialogHeuristic(_ windowLevel: MacOsWindowLevel?, _ cm: CancellationMode) async throws -> Bool { // todo cache
        try await macApp.isDialogHeuristic(windowId, windowLevel, cm)
    }

    func dumpAxInfo(_ cm: CancellationMode) async throws -> [String: Json] {
        try await macApp.dumpWindowAxInfo(windowId: windowId, cm)
    }

    @MainActor func getWindowLevel(_ cm: CancellationMode) async throws -> MacOsWindowLevel? {
        try await macApp.getWindowLevel(windowId, cm)
    }

    @MainActor func setNativeFullscreen(_ value: Bool) {
        invalidateSentFrame() // macOS changes the frame. Also, the pending frame job is canceled
        isNativeStateCheckRequested = true
        macApp.setNativeFullscreen(windowId, value)
    }

    @MainActor func setNativeMinimized(_ value: Bool) {
        invalidateSentFrame() // The pending frame job is canceled
        isNativeStateCheckRequested = true
        macApp.setNativeMinimized(windowId, value)
    }

    /// See ``Window/setAxFrame(_:_:)``
    @MainActor static func invalidateAllSentFrames() {
        for window in allWindowsMap.values { window.invalidateSentFrame() }
    }

    /// See ``Window/setAxFrame(_:_:)``
    @MainActor static func invalidateSentFrames(pid: pid_t) {
        for window in allWindowsMap.values where window.macApp.pid == pid {
            window.invalidateSentFrame()
        }
    }

    // skipClosedWindowsCache is an optimization when it's definitely not necessary to cache closed window.
    //                        If you are unsure, it's better to pass `false`
    /// - Returns: false if the window was already garbage collected
    @MainActor
    @discardableResult
    func garbageCollect(skipClosedWindowsCache: Bool) -> Bool {
        if MacWindow.allWindowsMap.removeValue(forKey: windowId) == nil {
            return false
        }
        if !skipClosedWindowsCache { cacheClosedWindowIfNeeded() }
        let parent = unbindAsClosed().parent
        moveFocusAfterClose(
            closedWindowParent: parent,
            closedWindowPid: app.pid,
            isClosedWindowAppRunning: RunningApps.isRunning(pid: app.pid) && isProcessAlive(app.pid),
            frontmost: RunningApps.frontmostHistory,
        )
        return true
    }

    override func getTitle(_ cm: CancellationMode) async throws -> String { try await macApp.getAxTitle(windowId, cm) ?? "" }

    /// The native state that the window is in for MarSpace: the container that it's in. What `getMacosWindowNativeState`
    /// answers while the app doesn't, so that nothing changes until it does
    @MainActor
    var nativeStateAsKnown: MacosWindowNativeState {
        switch parent {
            case is MacosFullscreenWindowsContainer: .nativeFullscreen
            case is MacosMinimizedWindowsContainer: .nativeMinimized
            default: .normal
        }
    }

    override func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { try await macApp.isMacosNativeFullscreen(windowId, cm) == true }
    override func isMacosMinimized(_ cm: CancellationMode) async throws -> Bool { try await macApp.isMacosNativeMinimized(windowId, cm) == true }
    @MainActor override func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState {
        try await macApp.getMacosWindowNativeState(windowId, cm) ?? .normal
    }

    @MainActor override func nativeFocus() {
        macApp.nativeFocus(windowId)
    }

    override func closeAxWindow() {
        garbageCollect(skipClosedWindowsCache: true)
        macApp.closeAndUnregisterAxWindow(windowId)
    }

    // todo it's part of the window layout and should be moved to layoutRecursive.swift
    /// - Parameter tile: the size of the tile of a tiling window (see ``Workspace/tileSizesWhileHidden()``). The window
    ///   gets it in the corner
    /// - Parameter nodeMonitorInfo: the monitor of the workspace of the window, which the caller knows: not walked up to
    ///   for every window
    @MainActor
    func hideInCorner(_ corner: OptimalHideCorner, tile: CGSize?, on nodeMonitorInfo: MonitorInfo) async throws {
        // Don't accidentally override prevUnhiddenEmulationPosition in case of subsequent `hideInCorner` calls
        if !isHiddenInCorner {
            guard let windowRect = try await getAxRect(.cancellable) else { return }
            // Check for isHiddenInCorner for the second time because of the suspension point above
            if !isHiddenInCorner {
                let topLeftCorner = windowRect.topLeftCorner
                let monitorRect = windowRect.center.monitorApproximation.rect // Similar to layoutFloatingWindow. Non idempotent
                let absolutePoint = topLeftCorner - monitorRect.topLeftCorner
                prevUnhiddenProportionalPositionInsideWorkspaceRect =
                    CGPoint(x: absolutePoint.x / monitorRect.width, y: absolutePoint.y / monitorRect.height)
                if isFloating {
                    lastFloatingSize = windowRect.size
                }
            }
        }
        // Its right edge at the left edge of the monitor in the bottom left corner: the width that it's going to have
        let width: CGFloat? = switch corner {
            case .bottomLeftCorner: if let tile { size(inTile: tile).width } else { try await getAxSize(.cancellable)?.width }
            case .bottomRightCorner: 0
        }
        let p = topLeftHidden(in: width == nil ? .bottomRightCorner : corner, width: width ?? 0, of: nodeMonitorInfo.visibleRect)
        // Nothing on the screen deals with it until it's shown again. What it makes of the size of its tile is read back:
        // the layout knows it when the workspace is shown (App Store refuses to be narrower than 1000)
        setAxFrame(p, tile.map(request(forTile:)), readBack: tile != nil)
    }

    /// Where the top left corner of the window goes to hide it in `corner` of `visibleRect`, one pixel of it on the screen
    /// - Parameter width: of the window, for the bottom left corner: its right edge is at the left edge of the screen
    override func topLeftHidden(in corner: OptimalHideCorner, width: CGFloat, of visibleRect: Rect) -> CGPoint {
        // Zoom will jump off if you do one pixel offset AeroSpace issue #527
        // todo this ad hoc won't be necessary once I implement optimization suggested by Zalim
        let isZoom = macApp.appId == .zoom
        return switch corner {
            case .bottomLeftCorner: visibleRect.bottomLeftCorner + (isZoom ? .zero : CGPoint(x: 1, y: -1)) + CGPoint(x: -width, y: 0)
            case .bottomRightCorner: visibleRect.bottomRightCorner - (isZoom ? .zero : CGPoint(x: 1, y: 1))
        }
    }

    @MainActor
    func unhideFromCorner() {
        guard let prevUnhiddenProportionalPositionInsideWorkspaceRect else { return }
        guard let nodeWorkspace else { return } // hiding only makes sense for workspace windows
        guard let parent else { return }

        switch getChildParentRelation(child: self, parent: parent) {
            // Just a small optimization to avoid unnecessary AX calls for non floating windows
            // Tiling windows should be unhidden with layoutRecursive anyway
            case .floatingWindow where floatingFrameToApply != nil:
                break // The layout gives it the frame of the floating workspace
            case .floatingWindow:
                let rect = unhiddenFrame(prevUnhiddenProportionalPositionInsideWorkspaceRect, size: lastFloatingSize, in: nodeWorkspace.workspaceMonitorInfo.rect)
                setAxFrame(rect.topLeftCorner, nil)
            case .macosNativeFullscreenWindow, .macosNativeHiddenAppWindow, .macosNativeMinimizedWindow,
                 .macosPopupWindow, .tiling, .rootTilingContainer, .shimContainerRelation: break
        }

        self.prevUnhiddenProportionalPositionInsideWorkspaceRect = nil
    }

    override var isHiddenInCorner: Bool {
        prevUnhiddenProportionalPositionInsideWorkspaceRect != nil
    }

    @MainActor override var floatingFrameWhenShown: Rect? {
        guard floatingFrameToApply == nil, let nodeWorkspace, let position = prevUnhiddenProportionalPositionInsideWorkspaceRect else {
            return super.floatingFrameWhenShown
        }
        return unhiddenFrame(position, size: lastFloatingSize, in: nodeWorkspace.workspaceMonitorInfo.rect)
    }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        try await macApp.getAxSize(windowId, cm)
    }

    override func sendAxFrame(_ topLeft: CGPoint?, _ size: CGSize?, readBack: UInt?, fitting: TileFitting?) {
        macApp.setAxFrame(windowId, topLeft, size, readBack: readBack, fitting: fitting)
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        try await macApp.getAxRect(windowId, cm)
    }
}

/// Where a floating window goes back to when its workspace is shown again: where it was on the monitor, kept on it
/// - Parameter position: its top left corner, in parts of the width and the height of the monitor
func unhiddenFrame(_ position: CGPoint, size: CGSize?, in monitor: Rect) -> Rect {
    // todo we probably should replace lastFloatingSize with proper floating window sizing
    // AeroSpace issue #1519
    let size = size ?? .zero
    let x = monitor.topLeftX + monitor.width * position.x
    let y = monitor.topLeftY + monitor.height * position.y
    return Rect(
        topLeftX: x.coerce(in: monitor.minX ... max(monitor.minX, monitor.maxX - size.width)),
        topLeftY: y.coerce(in: monitor.minY ... max(monitor.minY, monitor.maxY - size.height)),
        width: size.width,
        height: size.height,
    )
}

extension Window {
    @MainActor
    func relayoutWindow(on workspace: Workspace, _ cm: CancellationMode, forceTile: Bool = false) async throws {
        applyDwindleSplit(try await relayoutWindowDeferringDwindleSplit(on: workspace, cm, forceTile: forceTile))
    }

    /// The caller is responsible for applying or discarding the returned split (see ``DwindleSplit``)
    @MainActor
    func relayoutWindowDeferringDwindleSplit(on workspace: Workspace, _ cm: CancellationMode, forceTile: Bool = false) async throws -> DwindleSplit? {
        let data = forceTile
            ? unbindAndGetBindingDataForNewTilingWindow(workspace, window: self)
            : try await unbindAndGetBindingDataForNewWindow(self.asMacWindow().windowId, self.asMacWindow().macApp, workspace, window: self, cm)
        bind(to: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        return captureDwindleSplit()
    }

    /// Binds the window to the workspace the same way as newly detected tiling windows are bound
    @MainActor
    func bindAsNewTilingWindow(to workspace: Workspace) {
        let data = unbindAndGetBindingDataForNewTilingWindow(workspace, window: self)
        bind(to: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        applyDwindleSplit(captureDwindleSplit())
    }
}

// The function is private because it's unsafe. It leaves the window in unbound state
/// `wasTiling`: the window is known to be a tiling window, a dialog verdict of the heuristic is ignored
@MainActor
private func unbindAndGetBindingDataForNewWindow(
    _ windowId: OpaqueWindowId,
    _ macApp: MacApp,
    _ workspace: Workspace,
    window: Window?,
    _ cm: CancellationMode,
    wasTiling: Bool = false,
) async throws -> BindingData {
    let windowLevel = try await macApp.getWindowLevel(windowId, cm)
    return switch try await macApp.getAxUiElementWindowType(windowId, windowLevel, cm) {
        case .popup: BindingData(parent: macosPopupWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        case .dialog where !wasTiling: BindingData(parent: workspace.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        case .dialog, .window: unbindAndGetBindingDataForNewTilingWindow(workspace, window: window)
    }
}

// The function is private because it's unsafe. It leaves the window in unbound state
@MainActor
private func unbindAndGetBindingDataForNewTilingWindow(_ workspace: Workspace, window: Window?) -> BindingData {
    window?.unbindFromParent() // It's important to unbind to get correct data from below
    if let (tilingParent, index) = workspace.newTilingWindowAnchor?.nearestAliveTilingParent() {
        return BindingData(parent: tilingParent, adaptiveWeight: WEIGHT_AUTO, index: index + 1)
    } else {
        return BindingData(
            parent: workspace.rootTilingContainer,
            adaptiveWeight: WEIGHT_AUTO,
            index: INDEX_BIND_LAST,
        )
    }
}

@MainActor
func runOnWindowDetected(ifConventional window: Window) async {
    switch window.windowParentCases {
        case .tilingContainer, .floatingWindowsContainer, .macosMinimizedWindowsContainer,
             .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
            let layout = global_layoutForNextDetectedWindow
            global_layoutForNextDetectedWindow = nil
            defer {
                if let layout {
                    await LayoutCommand(args: LayoutCmdArgs(rawArgs: [], toggleBetween: [layout]))
                        .run(.defaultEnv.withWindowId(window.windowId), .emptyStdin)
                }
            }
            if let layout {
                await LayoutCommand(args: LayoutCmdArgs(rawArgs: [], toggleBetween: [layout]))
                    .run(.defaultEnv.withWindowId(window.windowId), .emptyStdin)
            }
            _ = await onWindowDetected(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, window)
        case .macosPopupWindowsContainer, nil:
            break
    }
}

@MainActor
func onWindowDetected(_ env: CmdEnv, _ io: CmdIo, _ window: Window) async -> Int32ExitCode {
    broadcastEvent(.windowDetected(
        windowId: window.windowId,
        workspace: window.nodeWorkspace?.name,
        appBundleId: window.app.rawAppBundleId,
        appName: window.app.name,
    ))
    var lastExitCode = Int32ExitCode.succ
    for callback in config.onWindowDetected where await callback.matcher.matches(window) {
        // A move by a rule isn't a move by the user: the app isn't remembered on that workspace
        lastExitCode = await WindowRuleContext.$isRunning.withValue(true) { await callback.run.run(env.withWindowId(window.windowId), io) }
        if !callback.checkFurtherCallbacks {
            return lastExitCode
        }
    }
    return lastExitCode
}

/// The user changed a window rule in the settings window: it runs on the open windows that it matches, as if they had just
/// opened (they don't have to be closed and opened again). Only this rule runs, on the windows that it would get: the first
/// rule that matches a window runs, the next ones only after rules that check them too
@MainActor
func runChangedWindowRule(_ ruleId: UUID) async {
    let rules = config.onWindowDetected
    guard rules.contains(where: { $0.ruleId == ruleId }) else { return } // Removed, or it does nothing yet
    // Taken before: a window that the rule moves to another workspace isn't met again there
    for window in Workspace.all.flatMap(\.allLeafWindowsRecursive) where window.lifeStatus != .dead {
        for rule in rules where await rule.matcher.matches(window) {
            if rule.ruleId == ruleId {
                // Not a move by the user: the app isn't remembered on that workspace
                _ = await WindowRuleContext.$isRunning.withValue(true) {
                    await rule.run.run(.defaultEnv.withWindowId(window.windowId), CmdIoImpl.emptyStdinIgnoringOut)
                }
                break
            }
            if !rule.checkFurtherCallbacks { break }
        }
    }
}
