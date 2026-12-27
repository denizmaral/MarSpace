import AppKit
import Common

/// The startup session (see initAppBundle) registers the windows that are there and puts them back into the layout of
/// the previous run. No other complete refresh session is started before it's over: the two would take turns (the
/// settings are applied right before, which asks for a session), and the other one registered windows as new ones,
/// laid them out before they were back at their places and persisted that layout. The session that follows the
/// startup session sees whatever happened meanwhile
@MainActor
private var isStartupSessionOver = false

/// The complete refresh sessions that were asked for in unit tests, which don't run them
@MainActor var completeRefreshSessionsAskedForInTests: [RefreshSessionEvent] = []
/// The scopes of ``completeRefreshSessionsAskedForInTests``
@MainActor var completeRefreshScopesAskedForInTests: [RefreshScope] = []

/// The complete refresh sessions that asked every app (see ``FullSweeps``). Not private for the tests
@MainActor
var fullSweeps = FullSweeps()

/// What MarSpace knows of the windows is what the apps have. false: since the screen was locked, no complete refresh session has asked all of them
@MainActor
var areTheWindowsKnown: Bool { fullSweeps.areComparable(in: WindowServerBlindness.shared.epoch) }

/// - Parameter scope: what may have changed, see ``RefreshScope``
@MainActor
func scheduleCancellableCompleteRefreshSession(
    _ event: RefreshSessionEvent,
    scope: RefreshScope = .everything,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) {
    if isUnitTest { // Complete refresh sessions talk to the real apps via accessibility
        completeRefreshSessionsAskedForInTests.append(event)
        completeRefreshScopesAskedForInTests.append(scope)
        return
    }
    if !isStartupSessionOver { return }
    // A burst of events is one session, one that runs isn't canceled by them: see SessionQueue
    SessionQueue.shared.scheduleHeavy(event, scope: scope, optimisticallyPreLayoutWorkspaces: optimisticallyPreLayoutWorkspaces)
}

@MainActor
func runHeavyCompleteRefreshSession(
    _ event: RefreshSessionEvent,
    scope requested: RefreshScope = .everything,
    assumeCancellable: Bool,
    layoutWorkspaces shouldLayoutWorkspaces: Bool = true,
    optimisticallyPreLayoutWorkspaces: Bool = false,
) async {
    let session = SessionName(.heavy, event)
    let state = signposter.beginInterval(#function, "session: \(session) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    defer { if event.isStartup { isStartupSessionOver = true } }
    if !EngineState.shared.isEnabled { return }
    // Asked for some apps and asks every app, because the last time is too long ago: what it finds of the other apps
    // wasn't notified (see FullSweeps)
    let plan = fullSweeps.begin(requested, now: .now, blindness: WindowServerBlindness.shared.observeNow)
    let scope = plan.scope
    let missed = MissedChanges(plan)
    let axCost = SessionAxCost(.session(session, scope: scope, asked: requested))
    defer { axCost.sessionDidFinish() }
    let res = await Result {
        try await $refreshSessionEvent.withValue(event) { try await AxStats.$session.withValue(axCost) {
            try await heavySteps(
                scope, missed: missed, layoutWorkspaces: shouldLayoutWorkspaces, optimisticallyPreLayoutWorkspaces: optimisticallyPreLayoutWorkspaces,
            ) { try await refresh(scope.pids, missed: missed, $0) }
        } }
    }
    switch res {
        case .success(()):
            missed.report(fullSweeps.end(plan, now: .now, blindness: WindowServerBlindness.shared.observeNow), to: axCost)
        case .failure(let err as CancellationError): check(assumeCancellable, "Non cancellable refresh session was canceled: \(err) (\(type(of: err)))")
        case .failure(let err): die("Illegal error: \(err)")
    }
}

/// What a heavy session does, step by step
/// - Parameter askTheApps: MarSpace gets their new windows, and loses the closed ones. Not called for `.layout`. It gets the focus of macOS that
///   the session read
@MainActor
func heavySteps(
    _ scope: RefreshScope,
    missed: MissedChanges,
    layoutWorkspaces shouldLayoutWorkspaces: Bool = true,
    optimisticallyPreLayoutWorkspaces: Bool = false,
    askTheApps: (NativeFocus) async throws -> Void,
) async throws {
    // The focus changes with the windows and the apps
    let nativeFocus = scope == .layout ? .notAsked : try await followTheFocusOfMacos()

    if shouldLayoutWorkspaces && optimisticallyPreLayoutWorkspaces { try await layoutWorkspaces() }

    await refreshModel_nonCancellable()
    if scope != .layout { try await askTheApps(nativeFocus) }
    // The windows were registered one by one, in an arbitrary order: back to their places of the previous run (when
    // the first windows of the previous run are there: the screen may be locked when MarSpace starts)
    WindowPlacementStore.restoreTilingTreesOfPreviousRunIfPending()
    gcMonitors()

    try await settleModel(scope, missed: missed, nativeFocus)
    SecureInputPanel.shared.refresh()
    if shouldLayoutWorkspaces { try await layoutWorkspaces() }
    giveMacosTheFocus(isFocusOfMarSpace: false, nativeFocus)
    Desk.shared.layoutDidFinish()
    FocusBorderController.shared.update()
    WindowPlacementStore.persistIfChanged()
}

/// The first step of every session that asks for it
@MainActor
private func followTheFocusOfMacos() async throws -> NativeFocus {
    guard let window = try await getNativeFocusedWindow(.cancellable) else {
        updateFocusCache(nil)
        return .noWindow
    }
    try await debugWindowsIfRecording(window, .cancellable)
    updateFocusCache(window)
    return .window(window)
}

/// The last steps of the model in a heavy session, after its windows are known. Then the menu bar item and the panel get it: not
/// before, a window that was just minimized would stay in them until the next session
@MainActor
private func settleModel(_ scope: RefreshScope, missed: MissedChanges, _ nativeFocus: NativeFocus) async throws {
    if scope != .layout { try await normalizeLayoutReason(scope.pids, missed: missed, nativeFocus) }
    settleWindows() // New windows (after the window rules) and windows back from macOS native states
    Desk.shared.takePicture()
}

/// - Parameter readOnly: The body doesn't change the model (e.g. list-* queries that status bars poll every second).
///   The session only refreshes the native focus, then runs the body. Still open: that isn't read-only itself. It may
///   register a newly focused window with its window rules, and moves the focus of MarSpace, outside of the queue. It
///   skips refreshModel (normalization, garbage collection, callbacks), layout, focus synchronization and the
///   follow-up complete refresh session, and it doesn't cancel a running complete refresh session
@MainActor
func runLightSession<T>(
    _ event: RefreshSessionEvent,
    _: RunSessionGuard,
    readOnly: Bool = false,
    body: @MainActor () async throws -> T,
) async throws -> T {
    let session = SessionName(readOnly ? .query : .light, event)
    let state = signposter.beginInterval(#function, "session: \(session) axTaskLocalAppThreadToken: \(axTaskLocalAppThreadToken?.idForDebug)")
    defer { signposter.endInterval(#function, state) }
    if readOnly { return try await lightSession(event, session, readOnly: true, body: body) }
    // One at a time with the other sessions that change the model; it cancels a heavy one that runs (see SessionQueue)
    return try await SessionQueue.shared.exclusively(event.isStartup ? .startup : .light, session) {
        try await lightSession(event, session, readOnly: false, body: body)
    }
}

@MainActor
private func lightSession<T>(_ event: RefreshSessionEvent, _ session: SessionName, readOnly: Bool, body: @MainActor () async throws -> T) async throws -> T {
    let axCost = SessionAxCost(.session(session))
    defer { axCost.sessionDidFinish() }
    return try await $refreshSessionEvent.withValue(event) { try await AxStats.$session.withValue(axCost) {
        let nativeFocus = try await followTheFocusOfMacos()
        let focusBefore = globalFocus.windowOrNil

        // Read-only sessions don't cancel a running complete refresh session, they may interleave with it at await
        // points. So they don't normalize the tree, garbage collect or run callbacks
        if readOnly { return try await body() }
        if !event.isFocusFollowsMouse { theUserDidMoreThanMovingTheMouse() }
        await refreshModel_nonCancellable()
        let result = try await body()
        await refreshModel_nonCancellable()

        let focusAfter = globalFocus.windowOrNil

        Desk.shared.takePicture()
        SecureInputPanel.shared.refresh()
        if !event.isFocusFollowsMouse { try await layoutWorkspaces() }
        giveMacosTheFocus(isFocusOfMarSpace: focusBefore != focusAfter && !event.keepsTheKeyboard, nativeFocus)
        Desk.shared.layoutDidFinish()
        FocusBorderController.shared.update()
        MoveFlash.shared.flashPending()
        movePointerAlongWithMovedWindow()
        WindowPlacementStore.persistIfChanged()
        if !event.isFocusFollowsMouse {
            // The apps that the session touched (see RefreshScope.afterLightSession)
            scheduleCancellableCompleteRefreshSession(event, scope: .afterLightSession(event, focusBefore: focusBefore, focusAfter: focusAfter))
        }
        return result
    } }
}

enum RunSessionGuard: Sendable {
    case forceRun

    @MainActor
    static var isServerEnabled: Self? { EngineState.shared.isEnabled ? forceRun : nil }
    @MainActor
    static func isServerEnabled(orIsEnableCommand command: (any Command)?) -> Self? {
        command is EnableCommand ? .forceRun : .isServerEnabled
    }
}

@MainActor
func refreshModel_nonCancellable() async {
    gcMonitors() // What follows depends on where the workspaces are
    if refreshSessionEvent?.isFocusFollowsMouse == true {
        await checkOnFocusChangedCallbacks_nonCancellable()
    } else {
        // The mouse up after a drag can be missed: the global monitor doesn't see it in MarSpace's own windows, and the
        // last session of the drag may be still under way and mark the window again. A window that stayed marked wasn't
        // laid out, and the layout changes weren't persisted until the next click: a restart brought an old layout back
        if currentlyManipulatedWithMouseWindowId != nil && !isLeftMouseButtonDown { endManipulationWithMouse() }
        settleWorkspaces() // The callbacks see them, and their windows, where the user does
        await checkOnFocusChangedCallbacks_nonCancellable()
        settleWindows() // E.g. a command moved a window to a floating workspace, or a callback showed another workspace
    }
}

/// What every command is followed by, before ``settleWindows()``: which workspaces there are, and on which monitor. Can be tried like that one
@MainActor
func settleWorkspaces() {
    Workspace.garbageCollectUnusedWorkspaces()
    Workspace.placeWorkspaces() // The settings may assign one to another monitor now
    Workspace.movePinnedWindowsToVisibleWorkspaces()
}

/// What every change of the windows is followed by: each one is where its workspace and its pin put it, and the trees are normalized.
/// It asks no app and runs nothing of the user, so a change can be tried with it (see `tryOut`)
@MainActor
func settleWindows() {
    Workspace.movePinnedWindowsToVisibleWorkspaces()
    Workspace.applyFloatingLayouts()
    normalizeContainers()
}

/// - Parameter pids: the apps that are asked for their windows, nil: every app. The windows of the others are what
///   MarSpace knows of them
/// - Parameter missed: the changes of the apps that the session wasn't asked for
@MainActor
private func refresh(_ pids: Set<pid_t>?, missed: MissedChanges, _ nativeFocus: NativeFocus) async throws {
    // Garbage collect terminated apps and windows before working with all windows
    let mapping = try await MacApp
        .refreshAllAndGetAliveWindowIds(frontmostAppBundleId: RunningApps.frontmost?.bundleId, only: pids)
    let aliveWindowIds = mapping.values.flatMap(\.keys).toSet()

    // The ones that the user closed with a command first: the cache is for windows that can be back, they don't get into it
    let gone = MacWindow.allWindows.filter { !aliveWindowIds.contains($0.windowId) }.splitByCloseRequest { WindowServerBlindness.shared.observeNow() }
    // The first closed window caches the world: the others are in it (see cacheClosedWindowIfNeeded), it isn't gathered
    // again for each of them
    var isWorldCached = false
    for (windows, isOnRequest) in [(gone.onRequest, true), (gone.others, false)] {
        for window in windows {
            missed.note(window.macApp.pid, "window \(window.windowId) closed")
            window.lifeStatus = .dead
            if window.garbageCollect(skipClosedWindowsCache: isOnRequest || isWorldCached, nativeFocus), !isOnRequest { isWorldCached = true }
        }
    }
    for (app, windows) in mapping {
        for (windowId, lifeStatus) in windows {
            if MacWindow.allWindowsMap[windowId] == nil {
                missed.note(app.pid, "window \(windowId) appeared")
            }
            try await MacWindow.getOrRegister(windowId: windowId, macApp: app, lifeStatus: lifeStatus).lifeStatus = lifeStatus
        }
    }

    // Garbage collect workspaces after apps, because workspaces contain apps.
    Workspace.garbageCollectUnusedWorkspaces()
}

func refreshObs(_: AXObserver, _ ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let notif = notif as String
    let isNativeStateChange = notif == kAXWindowMiniaturizedNotification || notif == kAXWindowDeminiaturizedNotification
    let nativeWindowId = isNativeStateChange ? ax.containingNativeWindowId() : nil
    let pid = ax.pid // The app whose windows may have changed (see RefreshScope)
    Task.startUnstructured { @MainActor in
        FocusBorderController.shared.stackingMayHaveChanged()
        if !EngineState.shared.isEnabled { return }
        if let nativeWindowId, let pid { // See normalizeLayoutReason
            Window.get(byNativeId: nativeWindowId, pid: pid)?.isNativeStateCheckRequested = true
        }
        if pid == nil { perfLogger.debug("notification \(notif, privacy: .public) without the app: everything is refreshed") }
        scheduleCancellableCompleteRefreshSession(.ax(notif), scope: .app(pid))
    }
}

enum OptimalHideCorner {
    case bottomLeftCorner, bottomRightCorner
}

@MainActor
private func layoutWorkspaces() async throws {
    defer { TrackpadColumnScrolling.update() } // The monitors that show a scrolling workspace, also while disabled
    if !EngineState.shared.isEnabled {
        for workspace in Workspace.all {
            workspace.allLeafWindowsRecursive.forEach { $0.unhideFromCorner() }
            try await workspace.layoutWorkspace() // Unhide tiling windows from corner
        }
        return
    }
    let monitors = globalUnsortedMonitorInfos
    var monitorToOptimalHideCorner: [MonitorPosition: OptimalHideCorner] = [:]
    for monitor in monitors {
        monitorToOptimalHideCorner[monitor.position] = optimalHideCorner(of: monitor, among: monitors)
    }

    // to reduce flicker, first unhide visible workspaces, then hide invisible ones
    for monitor in monitors {
        let workspace = monitor.visibleWorkspace
        workspace.allLeafWindowsRecursive.forEach { $0.unhideFromCorner() }
        try await workspace.layoutWorkspace()
    }
    for workspace in Workspace.all where !workspace.isVisible {
        let monitor = workspace.workspaceMonitorInfo
        let corner = monitorToOptimalHideCorner[monitor.position] ?? .bottomRightCorner
        let tiles = workspace.tileSizesWhileHidden()
        for window in workspace.windowsToHideInCorner {
            try await window.hideInCorner(corner, tile: tiles[window], on: monitor)
        }
    }
}

/// The corner of the monitor where the windows that aren't shown wait: the one that no other monitor is next to (the
/// window would be seen there)
@MainActor
func optimalHideCorner(of monitor: MonitorInfo, among monitors: [MonitorInfo]) -> OptimalHideCorner {
    let xOff = monitor.width * 0.1
    let yOff = monitor.height * 0.1
    // brc = bottomRightCorner
    let brc1 = monitor.rect.bottomRightCorner + CGPoint(x: 2, y: -yOff)
    let brc2 = monitor.rect.bottomRightCorner + CGPoint(x: -xOff, y: 2)
    let brc3 = monitor.rect.bottomRightCorner + CGPoint(x: 2, y: 2)

    // blc = bottomLeftCorner
    let blc1 = monitor.rect.bottomLeftCorner + CGPoint(x: -2, y: -yOff)
    let blc2 = monitor.rect.bottomLeftCorner + CGPoint(x: xOff, y: 2)
    let blc3 = monitor.rect.bottomLeftCorner + CGPoint(x: -2, y: 2)

    func contains(_ monitor: MonitorInfo, _ point: CGPoint) -> Int { monitor.rect.contains(point) ? 1 : 0 }
    let important = 10

    return monitors.sumOfInt { contains($0, blc1) + contains($0, blc2) + important * contains($0, blc3) } <
        monitors.sumOfInt { contains($0, brc1) + contains($0, brc2) + important * contains($0, brc3) }
        ? .bottomLeftCorner
        : .bottomRightCorner
}

extension Workspace {
    /// The windows that are moved to a corner of the screen while the workspace isn't shown. Not the windows that can't
    /// be moved: a window in macOS fullscreen, on another macOS Space or closed (its tombstone) refuses the position.
    /// A refused frame is sent again by the next layout (see ``Window/setAxFrame(_:_:readBack:)``): every refresh
    /// session made accessibility calls to the app of such a window (Zen in macOS fullscreen: its enhanced user
    /// interface switched off and on, and a position that it refused, for every command and every window event)
    @MainActor
    var windowsToHideInCorner: [Window] {
        allLeafWindowsRecursive.filter { $0.lifeStatus == .alive && !($0.parent is MacosFullscreenWindowsContainer) }
    }
}

@MainActor
private func normalizeContainers() {
    // Can't do it only for visible workspace because most of the commands support --window-id and --workspace flags
    for workspace in Workspace.all {
        workspace.normalizeContainers()
    }
}
