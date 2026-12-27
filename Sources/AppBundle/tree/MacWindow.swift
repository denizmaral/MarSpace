import AppKit
import Common

final class MacWindow: Window {
    let macApp: MacApp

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
        // A window that was tiling in the previous run is tiling again: the dialog heuristic may be wrong right now (the
        // subrole of a window of a hidden app or a minimized window is AXDialog, e.g. when AeroSpace restarts)
        let wasTiling = previousPlacement?.isFloating == false
        let asked = try await macApp.askNewWindow(windowId, macApp.getWindowLevel(windowId, .cancellable), .cancellable)
        let dialogLink = wasTiling ? nil : asked?.dialogLink
        let workspace = workspaceOfNewWindow(previous: previousPlacement?.workspace, link: dialogLink) {
            isStartup ? ((rect ?? macApp.rectOfWindowServer(windowId))?.center.monitorApproximation ?? mainMonitorInfo).visibleWorkspace : globalFocus.workspace
        }
        let type = typeOfNewWindow(asked, wasFloating: previousPlacement?.isFloating)
        let data = unbindAndGetBindingDataForNewWindow(type, workspace, window: nil, wasTiling: wasTiling)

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
        window.registerDialogLink(dialogLink, isPlaceKnown: previousPlacement != nil)

        try await window.didRegister(at: rect, dwindleSplit, isPlaceKnown: previousPlacement != nil) {
            try await debugWindowsIfRecording(window, matchingRules: $0, .cancellable)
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
    /// - Parameter nativeFocus: the focus of macOS when the session began
    /// - Returns: false if the window was already garbage collected
    @MainActor
    @discardableResult
    func garbageCollect(skipClosedWindowsCache: Bool, _ nativeFocus: NativeFocus) -> Bool {
        if MacWindow.allWindowsMap.removeValue(forKey: windowId) == nil {
            return false
        }
        if !skipClosedWindowsCache { cacheClosedWindowIfNeeded() }
        let left = WindowThatLeft(id: windowId, pid: app.pid, parent: unbindAsClosed().parent)
        moveFocusAfterItsWindowLeft(
            left, isAppRunning: RunningApps.isRunning(pid: app.pid) && isProcessAlive(app.pid), frontmost: frontmostHistory, nativeFocus,
        )
        return true
    }

    @MainActor override func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { try await macApp.isMacosNativeFullscreen(windowId, cm) == true }
    @MainActor override func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState {
        try await macApp.getMacosWindowNativeState(windowId, cm) ?? .normal
    }

    @MainActor override func sendNativeFocus() {
        macApp.nativeFocus(windowId)
    }

    override func sendCloseRequest(_ didAnswer: @escaping @MainActor @Sendable () -> Void) {
        macApp.pressCloseButton(windowId, didAnswer)
    }

    override func sendNativeStateRequest(_ request: NativeStateRequest, _ didAnswer: @escaping @MainActor @Sendable () -> Void) {
        macApp.askForNativeState(windowId, request, didAnswer)
    }

    /// Where the top left corner of the window goes to hide it in `corner` of `visibleRect`, one pixel of it on the screen
    /// - Parameter width: of the window, for the bottom left corner: its right edge is at the left edge of the screen
    override func topLeftHidden(in corner: OptimalHideCorner, width: CGFloat, of visibleRect: Rect) -> CGPoint {
        // Zoom will jump off if you do one pixel offset AeroSpace issue #527
        // todo this ad hoc won't be necessary once I implement optimization suggested by Zalim
        let isZoom = macApp.appId == .zoom
        return switch corner {
            case .bottomLeftCorner: visibleRect.bottomLeftCorner + (isZoom ? .zero : CGPoint(x: Self.lineInTheCorner, y: -Self.lineInTheCorner)) + CGPoint(x: -width, y: 0)
            case .bottomRightCorner: visibleRect.bottomRightCorner - (isZoom ? .zero : CGPoint(x: Self.lineInTheCorner, y: Self.lineInTheCorner))
        }
    }

    @MainActor override func getAxSize(_ cm: CancellationMode) async throws -> CGSize? {
        try await macApp.getAxSize(windowId, cm)
    }

    override func sendAxFrame(_ topLeft: CGPoint?, _ size: CGSize?, generation: UInt, readBack: Bool, fitting: TileFitting?) {
        macApp.setAxFrame(windowId, topLeft, size, generation: generation, readBack: readBack, fitting: fitting)
    }

    override func sendFloatingFrame(_ frame: FloatingFrame, generation: UInt) {
        macApp.setFloatingFrame(windowId, frame, generation: generation)
    }

    override func sendPlaceAtQuit(_ place: PlaceAtQuit, _ monitors: [MonitorRects], _ done: DispatchGroup) {
        macApp.setPlaceAtQuit(windowId, place, monitors, done)
    }

    @MainActor override func getAxRect(_ cm: CancellationMode) async throws -> Rect? {
        try await macApp.getAxRect(windowId, cm)
    }
}

extension Window {
    @MainActor
    func relayoutWindow(on workspace: Workspace, _ cm: CancellationMode, forceTile: Bool = false) async throws {
        applyDwindleSplit(try await relayoutWindowDeferringDwindleSplit(on: workspace, cm, forceTile: forceTile))
    }

    /// The caller is responsible for applying or discarding the returned split (see ``DwindleSplit``)
    @MainActor
    func relayoutWindowDeferringDwindleSplit(on workspace: Workspace, _ cm: CancellationMode, forceTile: Bool = false) async throws -> DwindleSplit? {
        let data: BindingData
        if forceTile {
            data = unbindAndGetBindingDataForNewTilingWindow(workspace, window: self)
        } else {
            let (macApp, level) = (asMacWindow().macApp, try await asMacWindow().getWindowLevel(cm))
            let type = try await macApp.getAxUiElementWindowType(windowId, level, cm)
            // Without an answer it's placed as a new one once there is one, with the window rules. That's right here: a window comes this far only when it's not known anymore what it was (it went from
            // one native state to another, or was taken for a popup) and its tile is gone. Else it goes back to its place, or to the floating ones, without a question
            if type == nil { schedulePopupRecheck() }
            data = unbindAndGetBindingDataForNewWindow(type ?? .popup, workspace, window: self)
        }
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

/// What an app says a window is
struct RecognizedWindow {
    let type: AxUiElementWindowType
    /// Only of a dialog
    let dialogLink: DialogLink?
}

/// - Parameter answer: nil: the app didn't answer. A popup then, for now: MarSpace leaves it alone, and it's asked again (``schedulePopupRecheck()``, and by every session of its
///   app). What is missing without an answer would make it a window or a popup by chance, for good
/// - Parameter wasFloating: in the previous run of MarSpace. nil: it wasn't there. It's where it was, there is nothing to find out
func typeOfNewWindow(_ answer: RecognizedWindow?, wasFloating: Bool?) -> AxUiElementWindowType {
    answer?.type ?? wasFloating.map { $0 ? .dialog : .window } ?? .popup
}

extension Window {
    /// A popup turned out to be a window (its app hadn't finished it, or didn't answer): it goes where a new one goes
    @MainActor
    func placeAsNewWindow(_ recognized: RecognizedWindow) async {
        let workspace = workspaceOfNewWindow(previous: nil, link: recognized.dialogLink) { globalFocus.workspace }
        let data = unbindAndGetBindingDataForNewWindow(recognized.type, workspace, window: self)
        bind(to: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        let dwindleSplit = captureDwindleSplit()
        registerDialogLink(recognized.dialogLink, isPlaceKnown: false)
        await runWindowRules(thenSplitting: dwindleSplit)
        goToIfItOpenedOnAHiddenWorkspace(isPlaceKnown: false)
    }
}

// The function is private because it's unsafe. It leaves the window in unbound state
/// `wasTiling`: the window is known to be a tiling window, a dialog verdict of the heuristic is ignored
@MainActor
private func unbindAndGetBindingDataForNewWindow(
    _ type: AxUiElementWindowType,
    _ workspace: Workspace,
    window: Window?,
    wasTiling: Bool = false,
) -> BindingData {
    switch type {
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

extension Window {
    /// The rules come first: one may move the window to another workspace, away from the window that it would split
    @MainActor
    func runWindowRules(thenSplitting dwindleSplit: DwindleSplit?) async {
        await runOnWindowDetected(ifConventional: self)
        applyDwindleSplit(dwindleSplit)
    }

    /// What a new window goes through once, right after its registration. The window is known from then on, so nobody would do it
    /// later: the recording, which asks the app and can be interrupted, comes last
    /// - Parameter frame: read just now. The window rules may start from it (a floating window that is moved or resized)
    /// - Parameter isPlaceKnown: the window is where it was in the previous run of MarSpace: it didn't open now
    /// - Parameter record: for `debug-windows`, with the window rules that matched before they ran: a rule may have moved the window
    @MainActor
    func didRegister(
        at frame: Rect?, _ dwindleSplit: DwindleSplit?, isPlaceKnown: Bool, record: (_ matchingRules: [Json]?) async throws -> Void,
    ) async throws {
        if let frame { observeFrame(frame) }
        let matchingRules = await matchingRulesIfRecording(self)
        if try await !restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: self) {
            await runWindowRules(thenSplitting: dwindleSplit)
            goToIfItOpenedOnAHiddenWorkspace(isPlaceKnown: isPlaceKnown)
        }
        do {
            try await record(matchingRules)
        } catch { // E.g. the session is canceled: its next question ends it
            windowsLogger.notice("the recording of window \(self.windowId, privacy: .public) was interrupted: \(String(describing: error), privacy: .public)")
        }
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

/// The user changed a window rule in the window of MarSpace: it runs on the open windows that it matches, as if they had just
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
