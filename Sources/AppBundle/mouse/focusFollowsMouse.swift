import AppKit
import Common

@MainActor private var focusFollowsMouseMonitor: Any? = nil
@MainActor private var focusFollowsTask: Task<(), any Error>? = nil
/// Not private for the tests: what the refresh sessions make of it (see ``resetFocusFollowsMouse(because:)``)
@MainActor var mouseTracker = FocusFollowsMouseTracker()

/// A panel of MarSpace that takes the keyboard for a moment (the search, the one of the menu bar item) keeps it while the mouse moves
/// - Parameter keyWindow: of MarSpace
@MainActor func focusMayFollowTheMouse(keyWindow: NSWindow?) -> Bool {
    !MissionControl.isActive && !(keyWindow is NSPanel)
}

@MainActor func syncFocusFollowsMouse(_ config: Config) {
    if config.focusFollowsMouse == (focusFollowsMouseMonitor != nil) {
        return
    }

    if !config.focusFollowsMouse {
        NSEvent.removeMonitor(focusFollowsMouseMonitor.orDie())
        focusFollowsMouseMonitor = nil
        focusFollowsTask?.cancel()
        focusFollowsTask = nil
        mouseTracker = FocusFollowsMouseTracker()
        return
    }

    // Interestingly, this callback seems to not fire when the mouse is down which is good,
    // because this is how I want it to work for windows/tabs/files dragging
    focusFollowsMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { @MainActor event in
        guard let token: RunSessionGuard = .isServerEnabled, focusMayFollowTheMouse(keyWindow: NSApp.keyWindow) else { return }
        let location = event.locationInWindow.withYAxisFlipped
        let move = mouseTracker.mouseMoved(
            to: location, focused: globalFocus.windowOrNil, focusChanges: focusChangesByOtherMeans, now: .now,
            windowsAt: { location in
                // MarSpace's own windows (its main window, the menu) are above the windows that it manages
                isOverOwnWindow(location.withYAxisFlipped) ? [] : location.monitorApproximation.visibleWorkspace.windowsThatTheMouseMayFocus(location)
            },
            frontmost: frontmostWindow(of:), desktop: { location.monitorApproximation.desktop },
        )
        if move != .stay { focusLogger.info("ffm \(String(describing: move), privacy: .public) over \(mouseTracker.windowIds.map(\.description).joined(separator: ","), privacy: .public)") }
        switch move {
            case .stay: return
            case .leave:
                focusFollowsTask?.cancel()
                return
            case .enter: focusFollowsTask?.cancel()
            case .recheck: break // No check is running (one at a time)
        }
        focusFollowsTask = Task.startUnstructured { @MainActor in
            // Ignores macOS menubar dropdown, but, unfortunately, it doesn't ignore non-native menu-like fake windows.
            // todo: It would be cool to somehow reuse isWindowHeuristic logic here
            let cost = SessionAxCost("window under the mouse") // Its calls and its duration are a line of the perf log
            let target = try await AxStats.$session.withValue(cost) { try await windowToFocus(UnderMouse.look(at: location)) }
            cost.sessionDidFinish()
            guard let target else { return }
            let checkpoint = FocusFollowsMouseCheckpoint.now
            // Not canceled by later mouse moves: the tracker took the window as the one under the mouse, it wouldn't try again
            Task.startUnstructured { @MainActor in
                try await runLightSession(.focusFollowsMouse, token) {
                    focusFollowsMouse(to: target, ifNothingChangedSince: checkpoint)
                }
            }
        }
    }
}

/// What the window that a check of focus-follows-mouse chose depends on: it isn't focused if that changed before the
/// session of the check runs
struct FocusFollowsMouseCheckpoint {
    /// ``focusChangesByOtherMeans``: the later action wins
    let focusChanges: UInt
    /// ``focusFollowsMouseResets``: the windows under the mouse changed without the mouse
    let resets: UInt

    @MainActor static var now: Self { Self(focusChanges: focusChangesByOtherMeans, resets: focusFollowsMouseResets) }
}

/// Counts ``resetFocusFollowsMouse(because:)``. A reset cancels the check that runs, not the session that focuses the
/// window that a check chose: e.g. a shortcut that switches the workspace layout keeps the focus where it is, its
/// session can run between the check and that session
@MainActor private(set) var focusFollowsMouseResets: UInt = 0

/// The session starts with the macOS focus, which may have changed since the check: e.g. an app that was just launched
/// focused its window (moved to another workspace by its window rule). The later action wins
@MainActor func focusFollowsMouse(to window: Window, ifNothingChangedSince checkpoint: FocusFollowsMouseCheckpoint) {
    guard focusChangesByOtherMeans == checkpoint.focusChanges else {
        focusLogger.info("ffm yields to the focus of \(globalFocus.windowOrNil?.windowId.description ?? "nil", privacy: .public)")
        return
    }
    guard focusFollowsMouseResets == checkpoint.resets else {
        focusLogger.info("ffm drops \(window.windowId.description, privacy: .public): the windows under the mouse changed without the mouse")
        return
    }
    // A layout since the check (e.g. a resize) may have moved its column off the screen, another workspace is shown, or
    // the workspace floats now
    guard !window.isWaitingInACorner, window.nodeWorkspace?.letsTheFocusFollowTheMouse != false else { return }
    theMouseFocuses(window)
    _ = window.focusWindow()
    window.nativeFocus()
}

/// The windows under the mouse changed without the mouse crossing a window border: another workspace is shown, Mission
/// Control was closed. The window under the mouse must not be focused until the mouse enters another window. Not when the
/// focus comes back from a window in macOS fullscreen (see ``checkOnFocusChangedCallbacks_nonCancellable()``)
@MainActor func resetFocusFollowsMouse(because reason: StaticString) {
    focusLogger.info("ffm takes the next windows as they are: \(reason, privacy: .public)")
    focusFollowsMouseResets &+= 1
    focusFollowsTask?.cancel()
    mouseTracker.takeTheNextWindowsAsTheyAre()
}

/// Decides when focus-follows-mouse checks which window is really under the mouse, and which window it focuses.
///
/// The focus follows the mouse when the window really under the mouse changes (like Hyprland's `mouse_refocus = false`):
/// - mouseMoved events arrive at the display refresh rate. An in-memory hit test against the observed frames of the
///   windows (``Window/observedFrame``: what the user sees, a window can be bigger than its tile) tells which windows are
///   under the mouse. Nothing happens while they stay the same: no accessibility calls and no refresh sessions
/// - When they change, the window on top is known without accessibility calls if it's the focused one (it's in front of
///   the others) or the only one. Otherwise, and before focusing another window, the accessibility API tells which window
///   is really on top: the windows overlap, a floating window can be behind a tiling one, a menu, a popover or a window
///   that AeroSpace doesn't manage can be over them
/// - The mouse enters a window, not a window the mouse. If other windows are now where the mouse was at the previous move, they moved (the columns of
///   a scrolling workspace, a slide, a window that was closed or opened): those are what the mouse was over, and the move is judged from there
/// - It's focused only if it's another window than the one that was really under the mouse before. Moving the mouse
///   doesn't steal the focus that was changed by other means (keyboard, Mission Control, cmd-tab) while the mouse stays
///   over the same window, also where it passes over the border of a window behind it
/// - A check of windows that the mouse entered before the focus was changed by other means doesn't focus anything: the later action wins (the
///   first accessibility call to an app can take a while)
@MainActor
struct FocusFollowsMouseTracker {
    static let recheckInterval: Duration = .milliseconds(100)

    enum MouseMove: Equatable {
        /// Over the same windows. Nothing to do
        case stay
        /// Over other windows, the window on top is known (none, the focused one, or the same as before): nothing to focus.
        /// A check under way is obsolete
        case leave
        /// Over other windows: check which window is really on top. A check under way is obsolete
        case enter
        /// Over the same windows, where the previous check found no window that AeroSpace manages on top (e.g. a menu):
        /// check again
        case recheck
    }

    /// The windows under the mouse as of the previous mouseMoved event
    private(set) var windowIds: Set<OpaqueWindowId>
    /// Of the previous mouseMoved event. nil: there was none
    private var location: CGPoint? = nil
    /// The window really on top under the mouse. nil: none that AeroSpace manages
    private weak var realWindow: Window?
    /// false: which window is on top under the mouse is not known (overlapping windows, not checked yet)
    private var isRealWindowKnown: Bool
    /// The earliest next check while no window that AeroSpace manages is found on top. nil: no check is needed, or one is
    /// running
    private var recheckAt: ContinuousClock.Instant? = nil
    /// ``focusChangesByOtherMeans`` when the mouse entered the windows that are checked
    private var focusChangesWhenEntered: UInt = 0
    /// The previous check found a window that isn't one of the windows under the mouse: one in macOS fullscreen, whose Space was shown, or the edge
    /// of the window next to them. The mouse enters them only when it's gone. Otherwise nothing that AeroSpace manages was on top (a menu, or
    /// macOS showed the desktop): the mouse had entered them before, and a focus that was changed by other means since then stays
    private var isOverAnotherWindow = false
    /// See ``takeTheNextWindowsAsTheyAre()``
    private var isBaselineNeeded = false
    /// The mouse was moved while the windows of the desktop weren't there (the Space of a window in macOS fullscreen covers them, see ``DesktopState``), and
    /// has been over none of them since then. The next one under the mouse is one that it enters, wherever the mouse was at its previous move: the
    /// windows come back, they didn't move. Until then, however long it takes: the focus is back before the windows are
    private var wasDesktopAway = false

    /// - Parameter windows: the windows under the mouse right now. The one on top (`top`, if known) is not focused until
    ///   the mouse enters another window
    init(windowsUnderMouse windows: [Window] = [], top: Window? = nil) {
        windowIds = Set(windows.map(\.windowId))
        realWindow = top
        isRealWindowKnown = top != nil || windows.isEmpty
    }

    /// The next mouse move takes the windows under the mouse as they are, without focusing: they changed without the mouse
    /// crossing a window border (e.g. another workspace is shown while the mouse rests)
    mutating func takeTheNextWindowsAsTheyAre() {
        isBaselineNeeded = true
        wasDesktopAway = false
        recheckAt = nil
    }

    /// - Parameter windowsAt: the windows whose observed frames contain a location. In memory
    /// - Parameter frontmost, desktop: see ``mouseMoved(over:before:focused:focusChanges:now:frontmost:desktop:)``
    mutating func mouseMoved(
        to location: CGPoint, focused: Window?, focusChanges: UInt, now: ContinuousClock.Instant,
        windowsAt: (CGPoint) -> [Window], frontmost: ([Window]) -> Window?, desktop: () -> DesktopState,
    ) -> MouseMove {
        let previous = self.location
        self.location = location
        return mouseMoved(
            over: windowsAt(location), before: { previous.map(windowsAt) }, focused: focused, focusChanges: focusChanges, now: now, frontmost: frontmost,
            desktop: desktop,
        )
    }

    /// - Parameter windows: under the mouse
    /// - Parameter before: the windows that are now where the mouse was at the previous move, nil if there was none. Asked only when the mouse is over other
    ///   windows than then: a move within a window costs one hit test
    /// - Parameter frontmost: the frontmost of the windows in the stacking of the window server, nil if unknown. Asked only where
    ///   windows overlap, when the mouse enters there or they moved under it
    /// - Parameter desktop: of the monitor that the mouse is on. Asked only when the mouse is over other windows than before, or over none
    /// - Parameter focusChanges: ``focusChangesByOtherMeans``
    mutating func mouseMoved(
        over windows: [Window], before: () -> [Window]?, focused: Window?, focusChanges: UInt, now: ContinuousClock.Instant, frontmost: ([Window]) -> Window?,
        desktop: () -> DesktopState,
    ) -> MouseMove {
        var areBack = false
        if isBaselineNeeded || windows.isEmpty || !isOver(windows) {
            let desktop = desktop()
            areBack = wasDesktopAway && desktop == .shown
            wasDesktopAway = desktop != .shown || wasDesktopAway && windows.isEmpty
            if isBaselineNeeded {
                // The next windows are those that come back: a shortcut left the Space of a window in macOS fullscreen, which takes a moment. Only until
                // the mouse is over one: where the user keeps every tile on another Space, the desktop stays like that
                isBaselineNeeded = desktop == .withoutItsWindows && windows.isEmpty
                if isBaselineNeeded { wasDesktopAway = false }
                let isWaiting = isBaselineNeeded && isOver(windows)
                take(windows, frontmost)
                return isWaiting ? .stay : .leave
            }
        }
        if !isOver(windows), !areBack, let before = before(), !isOver(before) {
            take(before, frontmost)
            if isOver(windows) { return .leave }
        }
        if isOver(windows) {
            guard let recheckAt, now >= recheckAt else { return .stay }
            self.recheckAt = nil
            if isOverAnotherWindow { focusChangesWhenEntered = focusChanges }
            return .recheck
        }
        windowIds = Set(windows.map(\.windowId))
        recheckAt = nil
        if windows.isEmpty {
            realWindow = nil
            isRealWindowKnown = true
            return .leave
        }
        // Not assumed to be the focused window: the focus can be ahead of the stacking (a focus that is still applied, an
        // app that is being activated) or behind it (a window that stays on top without being focused)
        let top = windows.count == 1 ? windows.first : frontmost(windows)
        if let top, top == focused || isRealWindowKnown && top === realWindow {
            realWindow = top
            isRealWindowKnown = true
            return .leave
        }
        focusChangesWhenEntered = focusChanges
        return .enter
    }

    private func isOver(_ windows: [Window]) -> Bool { windows.count == windowIds.count && windows.allSatisfy { windowIds.contains($0.windowId) } }

    /// The mouse is over these windows, and didn't enter them
    private mutating func take(_ windows: [Window], _ frontmost: ([Window]) -> Window?) {
        windowIds = Set(windows.map(\.windowId))
        let top = windows.count > 1 ? frontmost(windows) : windows.first
        realWindow = top
        isRealWindowKnown = top != nil || windows.isEmpty
        recheckAt = nil
    }

    /// - Parameter real: the window really on top under the mouse. nil: not managed by AeroSpace, a menu or a popover
    /// - Returns: the window to focus
    /// - Parameter focusChanges: ``focusChangesByOtherMeans``
    mutating func checked(real: Window?, focused: Window?, focusChanges: UInt, now: ContinuousClock.Instant) -> Window? {
        // The accessibility API finds the window in front, also one that waits in the bottom right corner of the screen
        // with a pixel of it on the screen: a column off the screen, a window of a workspace that isn't shown. The tile at
        // the right edge reaches the corner, the mouse enters it there. Such a window counts as no window that AeroSpace
        // manages: not focused (the screen would scroll to it, or show its workspace), and not remembered as the window
        // under the mouse (the mouse that enters it when it's shown focuses it)
        let real = real?.isWaitingInACorner == true ? nil : real
        let previous: Window?? = isRealWindowKnown ? .some(realWindow) : .none
        realWindow = real
        isRealWindowKnown = true
        // Checked again on the next mouse moves while the check doesn't find one of the windows under the mouse: a menu over
        // the window (it's focused when the menu is closed), or the edge of a window next to it (macOS hit tests a margin
        // around a window for resizing: the first mouse position after leaving a window can still be in it)
        let isOneOfTheWindows = real.map { windowIds.contains($0.windowId) } == true
        recheckAt = isOneOfTheWindows ? nil : now + Self.recheckInterval
        isOverAnotherWindow = real != nil && !isOneOfTheWindows
        guard let real, real != focused, previous.map({ real !== $0 }) ?? true, focusChanges == focusChangesWhenEntered,
              Self.mayFocus(real, from: focused)
        else { return nil }
        return real
    }

    /// A focused floating window keeps the focus over the tiling windows behind it: focusing a window raises it in macOS
    /// (there is no focus without raising), the floating window would disappear behind it. E.g. the mouse crosses Mail,
    /// which fills the workspace, on its way from the Dock to a small floating window in front of it. A click or a shortcut
    /// focuses the tiling window. Like Hyprland's `float_switch_override_focus = 0`, only where the windows overlap
    static func mayFocus(_ window: Window, from focused: Window?) -> Bool {
        guard let focused, focused.isFloating, !window.isFloating,
              let floatingFrame = focused.observedFrame, let frame = window.observedFrame
        else { return true }
        return floatingFrame.intersection(frame) == nil
    }
}

extension Workspace {
    /// Not on a floating workspace: its windows overlap, and focusing a window brings it to the front (in macOS there is
    /// no focus without raising). The mouse on its way to a window would bring every window that it crosses to the front,
    /// over the window that it goes to. A click focuses a window there
    @MainActor
    var letsTheFocusFollowTheMouse: Bool { !isFloatingLayout }

    /// The windows under the mouse that focus-follows-mouse may focus: none where the workspace doesn't let the focus
    /// follow the mouse. The mouse is over no window there, the first window that it enters on another monitor is focused
    @MainActor
    func windowsThatTheMouseMayFocus(_ location: CGPoint) -> [Window] {
        letsTheFocusFollowTheMouse ? windowsUnderMouse(location) : []
    }

    /// In-memory hit testing against the observed frames. No accessibility calls
    @MainActor
    func windowsUnderMouse(_ location: CGPoint) -> [Window] {
        var result: [Window] = []
        floatingWindowsContainer.appendWindows(at: location, to: &result)
        rootTilingContainer.appendWindows(at: location, to: &result)
        return result
    }
}

extension Window {
    /// Not shown, though a pixel of it is on the screen: a column of a scrolling workspace off the screen
    /// (``isParkedOffTheScreen``), or a window of a workspace that isn't shown. Both wait in a corner of the screen
    @MainActor
    fileprivate var isWaitingInACorner: Bool { isParkedOffTheScreen || nodeWorkspace?.isVisible == false }
}

extension TreeNode {
    @MainActor
    fileprivate func appendWindows(at location: CGPoint, to result: inout [Window]) {
        if let window = self as? Window {
            // A column off the screen: its observed frame is in the corner, the mouse that passes there must not focus it (the
            // screen would scroll to it)
            guard window.lifeStatus.isInhabited, !window.isParkedOffTheScreen else { return }
            if (window.observedFrame ?? window.lastAppliedLayoutPhysicalRect)?.contains(location) == true {
                result.append(window)
            }
        } else if let accordion = self as? TilingContainer, accordion.layout == .accordion {
            // One place on the screen: its most recent window. The others only peek out by the accordion padding
            guard accordion.lastAppliedLayoutPhysicalRect?.contains(location) == true, let child = accordion.mostRecentInhabitedChild else { return }
            if let window = child as? Window {
                result.append(window)
            } else {
                child.appendWindows(at: location, to: &result)
            }
        } else {
            for child in children { child.appendWindows(at: location, to: &result) }
        }
    }
}

/// What is at a location, as the accessibility API and the window server say it
struct UnderMouse {
    enum Element: Equatable {
        case window(nativeWindowId: CGWindowID)
        /// Its window isn't known: a menu, a popover, or the content of System Settings (it's drawn by other processes, its elements have no window
        /// attribute)
        case partOfApp(pid_t)
        /// It failed, or doesn't know the window
        case unknown
    }

    let location: CGPoint
    let element: Element
    /// The windows of other apps on the whole screen, front to back
    let windows: [WindowOnTheScreen]

    @concurrent
    nonisolated static func look(at location: CGPoint) async -> Self {
        Self(location: location, element: .at(location), windows: WindowOnTheScreen.ofOtherApps())
    }

    /// nil: a menu or a popover is in front, or the window isn't on the screen
    nonisolated private var top: WindowOnTheScreen? {
        switch element {
            case .window(let id): windows.first { $0.id == id } // Not only at the location: a sheet can be wider than its window
            // The topmost window of the app tells
            case .partOfApp(let pid): windows.at(location).first { $0.pid == pid }.flatMap { $0.isInTheNormalLayer ? $0 : nil }
            case .unknown: windows.at(location).topmost
        }
    }

    /// The window on top. An app knows the frame that it gave its window, and not that macOS shows it somewhere else: a click on the wallpaper moves
    /// all windows to the edges of the screen, and the first one that gets the focus brings all of them back. The Dock doesn't tell
    /// ``MissionControl`` about that view (macOS 27.2). So a window that isn't where its app says isn't under the mouse
    /// - Returns: nil also for a window that MarSpace doesn't manage
    @MainActor
    func window(managed: (WindowOnTheScreen) -> Window?) async throws -> Window? {
        guard let top, let window = managed(top), let frame = try await window.getAxRect(.cancellable) else { return nil }
        if frame.isAt(top.bounds) { return window }
        focusLogger.info("window \(window.windowId, privacy: .public) isn't where its app says: \(String(describing: frame), privacy: .public), on the screen \(String(describing: top.bounds), privacy: .public)")
        return nil
    }
}

extension UnderMouse.Element {
    nonisolated fileprivate static func at(_ location: CGPoint) -> Self {
        guard let element = AXUIElement.at(location) else { return .unknown }
        let window = element.get(Ax.roleAttr) == kAXWindowRole ? element : element.get(Ax.parentWindowRecursive)
        guard let window else { return element.pid.map(Self.partOfApp) ?? .unknown }
        // The mouse over a sheet is over the window that the sheet is attached to. A sheet that its app draws: the file picker
        // of a sandboxed app is drawn by another process (see above), its window isn't known here
        return (window.windowOfSheet?.windowId ?? window.containingNativeWindowId()).map(Self.window) ?? .unknown
    }
}

extension Rect {
    /// The app and the window server may round a frame differently, by less than a point
    fileprivate func isAt(_ bounds: CGRect) -> Bool {
        abs(minX - bounds.minX) < 1 && abs(minY - bounds.minY) < 1 && abs(width - bounds.width) < 1 && abs(height - bounds.height) < 1
    }
}

/// The end of a check of focus-follows-mouse
/// - Returns: the window to focus
@MainActor
func windowToFocus(
    _ underMouse: UnderMouse,
    now: @autoclosure () -> ContinuousClock.Instant = .now,
    managed: (WindowOnTheScreen) -> Window? = { Window.get(byNativeId: $0.id, pid: $0.pid) },
) async throws -> Window? {
    let real = try await underMouse.window(managed: managed)
    try checkCancellation()
    let focused = globalFocus.windowOrNil
    let target = mouseTracker.checked(real: real, focused: focused, focusChanges: focusChangesByOtherMeans, now: now())
    focusLogger.info("ffm checked: real \(real?.windowId.description ?? "nil", privacy: .public), focused \(focused?.windowId.description ?? "nil", privacy: .public), focus changes \(focusChangesByOtherMeans), focuses \(target?.windowId.description ?? "nothing", privacy: .public)")
    return target
}

/// The front most window at the location in the normal layer, of any other app than AeroSpace (the focus border)
nonisolated func topmostWindow(at location: CGPoint) -> WindowOnTheScreen? { WindowOnTheScreen.ofOtherApps().at(location).topmost }

nonisolated func isMenuBar(at location: CGPoint) -> Bool { WindowOnTheScreen.ofOtherApps().at(location).isMenuBarInFront }

/// The frontmost of the windows in the stacking of the window server. One query, no accessibility calls
@MainActor
private func frontmostWindow(of windows: [Window]) -> Window? {
    var byNativeId: [CGWindowID: Window] = [:]
    for case let window as MacWindow in windows {
        if let nativeWindowId = window.macApp.nativeWindowId(of: window.windowId) { byNativeId[nativeWindowId] = window }
    }
    return WindowOnTheScreen.ofOtherApps().lazy.compactMap { byNativeId[$0.id] }.first
}

/// A window of MarSpace (its main window, the menu) is the front most window under the mouse. One behind other windows
/// doesn't count. The window server is asked only when one of them is under the mouse at all
/// - Parameter cocoaLocation: in screen coordinates of AppKit (the origin at the bottom left)
@MainActor
private func isOverOwnWindow(_ cocoaLocation: CGPoint) -> Bool {
    let own = Set(NSApp.windows.lazy // Not the focus border: it ignores the mouse
        .filter { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(cocoaLocation) }
        .map(\.windowNumber))
    guard !own.isEmpty else { return false }
    return isOwnWindowInFront(at: cocoaLocation.withYAxisFlipped, ownWindowNumbers: own)
}
