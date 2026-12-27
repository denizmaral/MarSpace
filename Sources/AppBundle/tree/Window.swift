import AppKit
import Common

open class Window: TreeNode, Hashable {
    let windowId: OpaqueWindowId
    let app: any AbstractApp
    var lastFloatingSize: CGSize?
    var isFullscreen: Bool = false
    /// In a column of a scrolling workspace that is off the screen: it waits in the bottom right corner of the screen with
    /// a pixel of it on the screen, next to the Dock (see ``Layout/scrolling``). Not a target of the mouse. Set by the
    /// layout of the tiling tree
    var isParkedOffTheScreen: Bool = false
    /// A pinned floating window is on the workspace that its monitor shows. See ``PinCommand``
    var isPinned: Bool = false
    var noOuterGapsInFullscreen: Bool = false
    var layoutReason: LayoutReason = .standard
    var lifeStatus: WindowLifeStatus = .alive
    /// The sibling that gave half of its weight to this window (see `applyDwindleSplit`). It takes the weight back on close
    weak var dwindleSplitAnchor: TreeNode? = nil
    /// The last `swap` of the window in a direction: the opposite direction right after it swaps the windows back
    var lastDirectionalSwap: DirectionalSwap? = nil
    /// See ``setAxFrame(_:_:readBack:fitting:)``
    private var sentFrame: SentFrame? = nil
    /// Where the window is on the screen, as far as AeroSpace knows, without accessibility calls. Unlike the tile
    /// (``lastAppliedLayoutPhysicalRect``: the place in the tree), it's what the user sees: a window refuses a size
    /// smaller than its minimum (App Store is at least 1000 wide), or snaps to its character grid (Terminal).
    ///
    /// The frame that was sent, corrected when it's read back in the same accessibility job (``frameJobDidEnd(_:generation:at:)``).
    /// Floating windows are read by every layout (``observeFrame(_:)``). Code that deals with the screen (the focus
    /// border, focus-follows-mouse) uses it, the layout and the tree commands use the tile
    private(set) var observedFrame: Rect? = nil
    /// What the window made of the last tiles that it was given, and what it's asked for in them (see ``SizeFit``): an
    /// app can refuse a size (App Store is at least 1000 wide, System Settings at most 740), or round it (Terminal). The
    /// same tile gets the same answer again, wherever the window is (e.g. after a workspace switch hid it in a corner of
    /// the screen). A few: the size of its tile comes back after macOS fullscreen, or after a window was opened next to
    /// it and closed again. The most recent first
    private var fits: [SizeFit] = []
    private static let rememberedFits = 4
    /// What the window made of the last sizes that it was asked for while it floats, the most recent first. Apart from ``fits``: nothing is searched for a
    /// floating window, and what it makes of a size says nothing about how to fit it into a tile of that size
    private var floatingAnswers: [SizeAnswer] = []
    /// One for each share of a `resize`: a window that takes none of the longer ones must know that of all of them, or it's asked for the forgotten one again
    /// and never gets to the shortest one
    private static let rememberedFloatingAnswers = ResizeCmdArgs.Units.maxShares
    /// The fittings in a row that asked the window for other sizes in the same tile: it answers the whole frame otherwise
    /// than the asks. See ``searchesFit(inTile:)``
    private var refits: (tile: CGSize, count: Int)? = nil
    private static let maxRefits = 3
    /// The refresh sessions that were asked for in a row because of what the window made of its tile. See
    /// ``learn(_:isFitted:at:)``
    private var layoutRequestsAfterReadBack: (count: Int, last: ContinuousClock.Instant)? = nil
    /// Identifies the latest knowledge about the frame: a read back of an older send is stale
    private var frameGeneration: UInt = 0
    /// The native state (minimized, fullscreen) may have changed. See normalizeLayoutReason
    var isNativeStateCheckRequested: Bool = false
    /// The place in the tiling tree before a macOS native state. See ``enterMacosNativeState(_:prevParentKind:adaptiveWeight:)``
    var tilingSlot: TilingSlot? = nil
    /// The window floats because its workspace floats (see ``WorkspaceLayout/floating``): it's a tile again when the
    /// workspace tiles or scrolls, or when it's moved to a workspace that does. Not a window that floats on its own
    /// account (a dialog, `layout floating`)
    var isFloatedByWorkspaceLayout = false
    /// The user made the window a tile on this floating workspace (`layout tiling`): it stays a tile there
    weak var tiledOnFloatingWorkspace: Workspace? = nil
    /// The frame that the next layout gives the floating window, once its workspace is shown: of a floating workspace
    /// (``floatByWorkspaceLayout(on:)``), of a popped out window, or where a command moved it (``MoveCommand``, ``ResizeCommand``)
    var floatingFrameToApply: FloatingFrame? = nil
    /// Where the top left corner was before the window was hidden in a corner of the screen, in parts of the width and the
    /// height of the monitor (see `Window.hideInCorner`). nil: it isn't hidden
    var placeBeforeCorner: CGPoint? = nil
    /// Where the window was when its workspace stopped floating: it goes back there when the workspace floats again
    var floatingFrameOfWorkspaceLayout: Rect? = nil
    /// The window that the dialog belongs to. See ``takeAlong(from:)``
    var dialogLink: DialogLink? = nil
    /// The window is popped out (`pop-out`): what it was before
    var poppedOut: PoppedOutOrigin? = nil
    /// Where the window was the last time it was popped out: it pops out there again
    var lastPoppedOutFrame: Rect? = nil
    /// The floating frame whose job failed the last time, see ``frameWasNotApplied(generation:)``
    private var failedFloatingFrame: FloatingFrame? = nil
    /// The requests that the app hasn't answered yet, see ``askForNativeState(_:)``
    private var nativeStateRequestsUnderWay = 0
    /// When the user asked for the window last, see ``askToComeBackFromTheDock()``. nil: they didn't since it was minimized
    var askedToComeBackFromTheDockAt: ContinuousClock.Instant? = nil
    /// The period of the window server in which the user asked MarSpace to close the window. See ``wentOnRequest(_:)``
    fileprivate var closeRequestEpoch: UInt64? = nil

    @MainActor
    init(id: OpaqueWindowId, _ app: any AbstractApp, lastFloatingSize: CGSize?, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.windowId = id
        self.app = app
        self.lastFloatingSize = lastFloatingSize
        super.init(parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static func get(byId windowId: OpaqueWindowId) -> Window? { // todo make non optional
        isUnitTest
            ? Workspace.all.flatMap { $0.allLeafWindowsRecursive }.first(where: { $0.windowId == windowId })
            : MacWindow.allWindowsMap[windowId]
    }

    @MainActor static func get(byNativeId nativeWindowId: UInt32, pid: pid_t) -> Window? {
        MacApp.allAppsMap[pid]?.opaqueWindowId(of: nativeWindowId).flatMap { get(byId: $0) }
    }

    /// `close`. The app decides: it closes the window, asks back ("Do you want to save the changes?"), or refuses. So nothing changes here. The window goes when the
    /// app doesn't have it anymore, like after a click on its close button: the session that is asked for when the app has answered finds that, also for an app
    /// that doesn't tell when a window is closed
    @MainActor
    final func askToClose() {
        noteCloseRequest()
        let pid = app.pid
        sendCloseRequest { scheduleCancellableCompleteRefreshSession(.ax(kAXPressAction), scope: .app(pid)) }
    }

    /// The window is about to go because the user wants it: alone (``askToClose()``), or with its app
    @MainActor
    final func noteCloseRequest() { closeRequestEpoch = WindowServerBlindness.shared.epoch }

    /// The window, which its app doesn't have anymore, was closed because the user had asked MarSpace for it. While the window server is blind (the screen is locked), the
    /// apps don't tell their windows, and it can be back afterwards: a request from before such a period says nothing
    @MainActor
    final func wentOnRequest(_ blindness: BlindPeriods.Snapshot) -> Bool { !blindness.isBlind && closeRequestEpoch == blindness.epoch }

    /// - Parameter didAnswer: the app has taken the request. The window can be closed by then, or not
    @MainActor
    func sendCloseRequest(_ didAnswer: @escaping @MainActor @Sendable () -> Void) { die("Not implemented") }

    /// `macos-native-fullscreen`, `macos-native-minimize`, `macos-native-unminimize`. The window keeps its place until macOS says that it's in the state (`normalizeLayoutReason`): an app can
    /// refuse, also without telling, and a window is minimized only half a second later. The session after the answer finds a window that is fullscreen, or
    /// isn't anymore: macOS says so as soon as it has answered. A window that is minimized is notified (`refreshObs`). Measured on macOS 27.2 on 2026-12-27
    ///
    /// No frame is sent before the answer: it would arrive while macOS animates the window. A tile gets its frame from the next layout, a floating window has it in
    /// ``floatingFrameToApply``
    @MainActor
    final func askForNativeState(_ request: NativeStateRequest) {
        nativeStateRequestsUnderWay += 1
        sendNativeStateRequest(request) { [weak self] in
            guard let self else { return }
            nativeStateRequestsUnderWay -= 1
            isNativeStateCheckRequested = true
            scheduleCancellableCompleteRefreshSession(.ax(request.attribute.key), scope: .app(app.pid))
        }
    }

    /// `macos-native-unminimize`. The window gets the focus when macOS says that it's back (`normalizeLayoutReason`): macOS shows it, but leaves the keyboard where it
    /// is (seen on macOS 27.2.1 on 2026-12-27, two windows of an app that wasn't in front). Of several that are back at once, the one that was asked for last gets it.
    ///
    /// If the app refuses, the request stays until the window is back in another way or minimized again. That takes the focus from nobody: a window that comes back by a
    /// click in the Dock has it already
    @MainActor
    final func askToComeBackFromTheDock() {
        askedToComeBackFromTheDockAt = .now
        askForNativeState(.minimized(false))
    }

    /// See ``askForNativeState(_:)``
    final var isAskedForNativeState: Bool { nativeStateRequestsUnderWay > 0 }

    /// - Parameter didAnswer: the app has taken the request or refused it, or it doesn't have the window anymore. Called once, whatever happens
    @MainActor
    func sendNativeStateRequest(_ request: NativeStateRequest, _ didAnswer: @escaping @MainActor @Sendable () -> Void) { die("Not implemented") }

    @MainActor
    @discardableResult
    override func bind(to newParent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int, recency: BindingRecency = .most) -> BindingData? {
        // Placed somewhere else (e.g. moved by a command) while in a macOS native state: it doesn't go back to its old place
        if tilingSlot != nil,
           !(newParent is MacosFullscreenWindowsContainer || newParent is MacosHiddenAppsWindowsContainer || newParent is MacosMinimizedWindowsContainer)
        {
            tilingSlot = nil
        }
        if newParent is TilingContainer { // Tiled: it has its place in the layout of one workspace
            isPinned = false
            poppedOut = nil
        }
        return super.bind(to: newParent, adaptiveWeight: adaptiveWeight, index: index, recency: recency)
    }

    /// Unbinds the window that was closed
    @MainActor
    @discardableResult
    final func unbindAsClosed() -> BindingData {
        returnWeightToDwindleSplitAnchor()
        return unbindFromParent()
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(windowId)
    }

    @MainActor func getAxSize(_ cm: CancellationMode) async throws -> CGSize? { die("Not implemented") }
    /// See ``AbstractApp/title(of:_:)``
    @MainActor final func getTitle(_ cm: CancellationMode) async throws -> String { try await app.title(of: windowId, cm) ?? "" }

    @MainActor func isMacosFullscreen(_ cm: CancellationMode) async throws -> Bool { false }
    @MainActor func getMacosWindowNativeState(_ cm: CancellationMode) async throws -> MacosWindowNativeState { die("Not implemented") }

    /// The native state that the window is in for MarSpace: the container that it's in. What `getMacosWindowNativeState`
    /// answers while the app doesn't, so that nothing changes until it does
    @MainActor
    final var nativeStateAsKnown: MacosWindowNativeState {
        switch parent {
            case is MacosFullscreenWindowsContainer: .nativeFullscreen
            case is MacosMinimizedWindowsContainer: .nativeMinimized
            default: .normal
        }
    }

    var isHiddenInCorner: Bool { placeBeforeCorner != nil }

    /// Where the floating window is on the screen, or where it's going to be when its workspace is shown: what the floating
    /// layout is about to give it, or where it was before it was hidden in a corner. nil: MarSpace doesn't know it yet
    @MainActor var floatingFrameWhenShown: Rect? {
        if let floatingFrameToApply { return floatingFrameToApply.rect }
        return isHiddenInCorner ? floatingFrameBeforeCorner : observedFrame
    }

    /// Where the floating window that is hidden in a corner goes back to. A window whose size isn't known goes to its place, wherever its
    /// other edges are then
    @MainActor private var floatingFrameBeforeCorner: Rect? {
        guard let placeBeforeCorner, let monitor = nodeMonitorInfo else { return nil }
        // todo we probably should replace lastFloatingSize with proper floating window sizing
        // AeroSpace issue #1519
        let size = lastFloatingSize ?? observedFrame?.size ?? .zero
        return Rect(topLeftX: 0, topLeftY: 0, width: size.width, height: size.height).moved(to: placeBeforeCorner, on: monitor.rect)
    }

    /// The workspace of the window isn't shown: it waits in a corner of the screen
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
                placeBeforeCorner = windowRect.place(on: windowRect.center.monitorApproximation.rect) // Similar to layoutFloatingWindow. Non idempotent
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

    /// The workspace of the window is shown again
    @MainActor
    func unhideFromCorner() {
        guard isHiddenInCorner, nodeWorkspace != nil else { return } // hiding only makes sense for workspace windows
        guard let parent else { return }

        switch getChildParentRelation(child: self, parent: parent) {
            // Just a small optimization to avoid unnecessary AX calls for non floating windows
            // Tiling windows should be unhidden with layoutRecursive anyway
            case .floatingWindow where floatingFrameToApply != nil:
                break // The layout gives it that frame
            case .floatingWindow:
                placeFloating(floatingFrameBeforeCorner?.topLeftCorner, nil)
            // It went to the corner like the others. It doesn't wait for its app: while MarSpace is off, nothing is laid out when the app is back
            case .macosNativeHiddenAppWindow:
                if isOneOfTheFloatingWindows, !applyFloatingFrame() { placeFloating(floatingFrameBeforeCorner?.topLeftCorner, nil) }
            case .macosNativeFullscreenWindow:
                if isOneOfTheFloatingWindows { return } // macOS gives it no other place now: it goes there when it floats again
            case .macosNativeMinimizedWindow, .macosPopupWindow, .tiling, .rootTilingContainer, .shimContainerRelation: break
        }

        placeBeforeCorner = nil
    }

    /// Where the top left corner of the window goes to hide it in `corner` of `visibleRect` (see `Window.hideInCorner`)
    /// - Parameter width: of the window, for the bottom left corner: its right edge is at the left edge of the screen
    func topLeftHidden(in corner: OptimalHideCorner, width: CGFloat, of visibleRect: Rect) -> CGPoint {
        switch corner {
            case .bottomLeftCorner: visibleRect.bottomLeftCorner + CGPoint(x: Self.lineInTheCorner - width, y: -Self.lineInTheCorner)
            case .bottomRightCorner: visibleRect.bottomRightCorner - CGPoint(x: Self.lineInTheCorner, y: Self.lineInTheCorner)
        }
    }

    /// What is seen of a window in a corner, in both directions: macOS doesn't let a window go completely off the screen
    static let lineInTheCorner: CGFloat = 1

    /// macOS gives the window the focus, later: see ``MacosFocus``
    @MainActor func nativeFocus() {
        macosFocus.ask(for: windowId, of: app.pid)
        sendNativeFocus()
    }
    @MainActor func sendNativeFocus() { die("Not implemented") }
    @MainActor func getAxRect(_ cm: CancellationMode) async throws -> Rect? { die("Not implemented") }
    func getCenter(_ cm: CancellationMode) async throws -> CGPoint? { try await getAxRect(cm)?.center }

    /// Sends the frame to the window, unless exactly the same frame was already sent.
    ///
    /// The layout runs at the end of every refresh session, and most of the time nothing changes. Each send costs
    /// several accessibility round trips to the app (and wakes the app up), so unchanged frames are skipped. The sent
    /// frame is forgotten (``invalidateSentFrame()``) whenever the window was moved or resized by somebody else
    /// (``followReport(_:at:)``: macOS reports the moves of MarSpace too), or may have been: failed AX writes, app
    /// activation, Space/display changes, wake, etc. Also when another native tab stands for the window: it never got the
    /// frame (see `NativeWindows.TabChange.handOver()`)
    ///
    /// For a frame that every layout sends again: it's lost if the app is asked for a macOS state now, or if the job fails. The one that a floating window gets once goes
    /// through ``placeFloating(_:_:)`` or ``floatingFrameToApply``
    ///
    /// - Parameter readBack: read the frame back after it's applied, see ``observedFrame``. Not needed for a window that
    ///   is hidden in a corner of the screen
    /// - Parameter fitting: the window is a tile on the screen: the job of its app fits it into its tile (see
    ///   ``TileFitting``), `size` is what it's asked for first (``request(forTile:)``)
    @MainActor
    final func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?, readBack: Bool = true, fitting: TileFitting? = nil) {
        send(topLeft, size, readBack: readBack, fitting: fitting, floating: nil)
    }

    /// Moves or resizes a floating window by a command, or back from the corner. No layout does it again: if it can't be done now, the whole frame waits in
    /// ``floatingFrameToApply``
    /// - Parameter topLeft: nil: it stays where it is, or where it's going to be (``floatingFrameWhenShown``). The same for `size`
    @MainActor
    final func placeFloating(_ topLeft: CGPoint?, _ size: CGSize?) {
        var whole: FloatingFrame? = nil
        if let known = floatingFrameWhenShown, let screen = nodeMonitorInfo?.visibleRect {
            whole = FloatingFrame(Rect(topLeft: topLeft ?? known.topLeftCorner, size: size ?? known.size), on: screen)
        }
        if isAskedForNativeState {
            floatingFrameToApply = whole ?? floatingFrameToApply
        } else {
            send(topLeft, size, readBack: true, fitting: nil, floating: whole)
        }
    }

    /// - Parameter floating: what the window gets if the job fails
    @MainActor
    private func send(_ topLeft: CGPoint?, _ size: CGSize?, readBack: Bool, fitting: TileFitting?, floating: FloatingFrame?) {
        var expected: Rect? = nil
        if let origin = topLeft ?? observedFrame?.topLeftCorner, let size = size.map(expectedSize(of:)) ?? observedFrame?.size {
            expected = Rect(topLeft: origin, size: size)
        }
        guard isAboutToSend(FrameRequest(topLeft: topLeft, size: size), expected, floating) else { return }
        sendAxFrame(topLeft, size, generation: frameGeneration, readBack: readBack, fitting: readBack ? fitting : nil)
    }

    /// Like ``setAxFrame(_:_:readBack:fitting:)``, for a window that is placed by the size that its app makes of it
    @MainActor
    final func setFloatingFrame(_ frame: FloatingFrame) {
        let rect = frame.rect
        let expected = frame.rect(for: expectedFloatingSize(of: rect.size))
        guard isAboutToSend(FrameRequest(topLeft: rect.topLeftCorner, size: rect.size), expected, frame) else { return }
        sendFloatingFrame(frame, generation: frameGeneration)
    }

    /// The window gets the frame that waits for it. It goes on waiting while the app is asked for a macOS state (``askForNativeState(_:)``)
    /// - Returns: false: there is none
    @MainActor
    final func applyFloatingFrame() -> Bool {
        guard let frame = floatingFrameToApply else { return false }
        if isAskedForNativeState { return true }
        floatingFrameToApply = nil
        lastFloatingSize = frame.rect.size
        setFloatingFrame(frame)
        isShownFloating(at: frame.rect)
        return true
    }

    /// - Parameter expected: what the window is expected to make of it (``observedFrame``), until it's read back: the layout runs in a refresh
    ///   session, which updates the focus border at its end. nil: it isn't known where the window is
    /// - Parameter floating: see ``SentFrame/floating``
    /// - Returns: false if exactly the same frame was already sent, or if no frame is sent now (``askForNativeState(_:)``): then the next layout sends it
    @MainActor
    private func isAboutToSend(_ request: FrameRequest, _ expected: Rect?, _ floating: FloatingFrame?) -> Bool {
        // Placed by something else (e.g. hidden with its workspace, made floating): a slide doesn't take it back
        if !ScrollAnimation.isWriting { ScrollAnimation.stop(self) }
        if request == sentFrame?.request { return false }
        if isAskedForNativeState { return false } // `sentFrame` stays the last one that was sent
        frameGeneration &+= 1
        // A report that was put off for a frame that never arrived waits for the one that replaces it
        let putOff = sentFrame.flatMap { $0.isApplied ? nil : $0.putOffReport }
        sentFrame = SentFrame(request: request, generation: frameGeneration, expected: expected, floating: floating, putOffReport: putOff)
        if let expected { setObservedFrame(expected, updatesFocusBorder: false) }
        return true
    }

    /// What the window makes of `request`, as far as it's known: its answer the last time, otherwise `request` itself
    /// (most windows accept it)
    private func expectedSize(of request: CGSize) -> CGSize {
        fits.first(where: { $0.request == request })?.got ?? request
    }

    /// The same for a window that floats
    final func expectedFloatingSize(of request: CGSize) -> CGSize {
        floatingAnswers.first(where: { $0.request == request })?.got ?? expectedSize(of: request)
    }

    private func remember(_ fit: SizeFit) {
        fits.removeAll(where: { $0.tile == fit.tile })
        fits.insert(fit, at: 0)
        if fits.count > Self.rememberedFits { fits.removeLast() }
    }

    /// What the window made of `tile` the last time, nil if it's not known
    @MainActor
    final func fit(forTile tile: CGSize) -> SizeFit? {
        let gaps = config.gaps.inner.size
        return fits.first(where: { $0.tile == tile && $0.gaps == gaps })
    }

    /// What the window is asked for in `tile`: the size that fits into it, as far as it's known, otherwise the tile
    @MainActor
    final func request(forTile tile: CGSize) -> CGSize {
        fit(forTile: tile).flatMap { $0.isSettled ? $0.request : nil } ?? tile
    }

    /// The window is asked for less in `tile` if it rounds it up (see ``TileFitting/searches``). Not after
    /// ``maxRefits`` fittings in a row that asked it for other sizes in this tile: the first one learns what it makes of
    /// the tile, the next ones find the fit known and answer it right away. A window that answers the whole frame
    /// otherwise than the asks (Terminal answered 785 to a frame with a height of 777.5, and 771 to the same size alone)
    /// is asked again whenever its frame is sent again in this tile: its app was activated, the Space or the screens
    /// changed, somebody moved it. The asks themselves don't lay it out again (``followReport(_:at:)``), but a window that
    /// still changes after its frame job does (an app that moves or resizes it late): without the limit, it would be asked
    /// forever. It's placed for what it makes of the frame then, until its tile changes
    final func searchesFit(inTile tile: CGSize) -> Bool {
        guard let refits, refits.tile == tile else { return true }
        return refits.count < Self.maxRefits
    }

    /// See ``searchesFit(inTile:)``
    @MainActor
    private func countRefit(_ negotiation: SizeFitNegotiation) {
        let tile = negotiation.fit.tile
        if let refits, refits.tile != tile { self.refits = nil } // Another tile: the window is asked for less again
        guard searchesFit(inTile: tile) else { return }
        guard negotiation.askedAgain else { // It answered as known, or took the first size
            refits = nil
            return
        }
        let count = (refits?.count ?? 0) + 1
        refits = (tile, count)
        if count == Self.maxRefits {
            layoutLogger.notice("window \(self.windowId, privacy: .public) of \(self.app.name ?? "?", privacy: .public) answers the frame otherwise than the asks in tile \(tile.debugDescription, privacy: .public): it isn't asked for other sizes there anymore")
        }
    }

    /// The size of the window in `tile`, as far as it's known (see ``SizeFit/size``)
    @MainActor
    final func size(inTile tile: CGSize) -> CGSize {
        (fit(forTile: tile) ?? .assumed(tile, gaps: config.gaps.inner.size)).size
    }

    /// The window reaches beyond the gap after its tile, as far as it's known: it covers a part of the tile next to it.
    /// Windows are moved off each other only then (see `TilingContainer.layoutTiles`). A window that reaches only into
    /// the gap covers nothing
    @MainActor
    final var isBiggerThanTile: Bool {
        guard let tile = lastAppliedLayoutPhysicalRect?.size else { return false }
        return (fit(forTile: tile) ?? .assumed(tile, gaps: config.gaps.inner.size)).isBiggerThanTile
    }

    /// The next ``setAxFrame(_:_:readBack:fitting:)`` sends the frame even if it's the same as the previous one
    @MainActor
    final func invalidateSentFrame() {
        sentFrame = nil
        frameGeneration &+= 1 // The window may have moved since a read back that is under way
    }

    /// macOS reported that the window was moved or resized. It reports the frames of MarSpace too, after the job that set
    /// them: then the window is where MarSpace put it, with the size that it made of it, and nothing is to be done.
    /// Otherwise somebody else did it (the user, its app, another program), and the sent frame is forgotten: the next
    /// layout sends it again.
    ///
    /// While a frame is on its way, the report is older than that frame: the thread of the app starts a task on the main actor
    /// for each of its reports and for the end of each job, `Task.init` enqueues it there directly, and they run in that order.
    /// So the frame replaces what was reported, and the report is put off: it's followed if the job fails. A frame that sets
    /// only the place or only the size (the steps of a slide, `layout floating`) replaces only that. The other half is compared
    /// right away, and nothing is put off if somebody else changed it
    /// - Parameter frame: where the window is, read on the thread of its app when the report came. nil: the app didn't tell
    @MainActor
    final func followReport(_ event: RefreshSessionEvent, at frame: Rect?) -> FrameReportOrigin {
        if let sentFrame, let expected = sentFrame.expected {
            if sentFrame.isApplied {
                if frame?.isAt(expected) == true { return .ownFrame }
            } else if sentFrame.request.willReplace(frame, by: expected) {
                self.sentFrame?.putOffReport = event
                return .putOff
            }
        }
        invalidateSentFrame()
        return .somebodyElse
    }

    /// Every job that sets a frame ends with this, whatever happened, unless it's canceled (see `MacApp.setFrameJobs`)
    /// - Parameter generation: the send
    @MainActor
    final func frameJobDidEnd(_ result: FrameJobResult, generation: UInt, at now: ContinuousClock.Instant = .now) {
        if case .notApplied = result {} else if sentFrame?.generation == generation { failedFloatingFrame = nil }
        switch result {
            case .notApplied: frameWasNotApplied(generation: generation)
            case .applied: if sentFrame?.generation == generation { sentFrame?.isApplied = true }
            case .readBack(let frame, let fitted, let floating):
                frameWasReadBack(frame, generation: generation, fitted: fitted, floating: floating, at: now)
        }
    }

    /// The next layout sends the frame again. Not if another one was sent meanwhile. A report that was put off for the frame is followed now.
    ///
    /// No layout has the frame of a floating window: it waits again (``floatingFrameToApply``), e.g. until the window has left macOS fullscreen, where macOS refuses
    /// it. A session is asked for, which finds that out, or sends the frame right away: if it waited for whichever session comes next, the user could have moved the
    /// window meanwhile. Once: a window that can't be moved would get it from every layout, also after the user has moved it
    @MainActor
    private func frameWasNotApplied(generation: UInt) {
        guard let sentFrame, sentFrame.generation == generation else { return }
        invalidateSentFrame()
        var event = sentFrame.putOffReport
        if let frame = sentFrame.floating, isOneOfTheFloatingWindows, floatingFrameToApply == nil {
            if frame == failedFloatingFrame {
                failedFloatingFrame = nil
                layoutLogger.notice("window \(self.windowId, privacy: .public) of \(self.app.name ?? "?", privacy: .public) didn't take its floating frame twice: it stays where it is")
            } else {
                failedFloatingFrame = frame
                floatingFrameToApply = frame
                event = event ?? .frameNotApplied
            }
        }
        if let event { scheduleCancellableCompleteRefreshSession(event, scope: .app(app.pid)) }
    }

    /// - Parameter generation: the send that the frame was read back for
    /// - Parameter fitted: the job of the app fitted the window into its tile (see ``TileFitting``)
    /// - Parameter floating: the window floats, and the job of the app gave it this frame
    @MainActor
    private func frameWasReadBack(_ frame: Rect, generation: UInt, fitted: FittedFrame?, floating: FloatingFrame?, at now: ContinuousClock.Instant) {
        let asked = floating?.rect.size
        // What the window makes of its tile is the app's: learned also if the window was sent another frame or moved
        // meanwhile
        if let fitted {
            logFitting(fitted)
            countRefit(fitted.negotiation)
            learn(fitted.negotiation.fit, at: now)
        }
        if let asked { // Also if it answers otherwise than the last time (e.g. Terminal with another font)
            floatingAnswers.removeAll(where: { $0.request == asked })
            floatingAnswers.insert(SizeAnswer(request: asked, got: frame.size), at: 0)
            if floatingAnswers.count > Self.rememberedFloatingAnswers { floatingAnswers.removeLast() }
        }
        if sentFrame?.generation == generation {
            // Where the job put it, not where it was read: somebody may have moved it in between
            let topLeft = fitted?.topLeft ?? floating?.rect(for: frame.size).topLeftCorner ?? sentFrame?.expected?.topLeftCorner
            sentFrame?.expected = topLeft.map { Rect(topLeft: $0, size: frame.size) }
            sentFrame?.isApplied = true
            // The next layout with the same fit sends nothing
            if let fitted { sentFrame?.request = FrameRequest(topLeft: fitted.topLeft, size: fitted.negotiation.fit.request) }
        }
        guard generation == frameGeneration else { return } // Sent again or moved meanwhile: a newer read back follows
        if fitted == nil, asked == nil, let asked = sentFrame?.request.size, !fits.contains(where: { $0.isSettled && $0.request == asked }) {
            // E.g. in a corner of the screen: what it made of the size of its tile, the first time. A fit found on the
            // screen stays what it is: the window is asked again when it's shown, if it answers otherwise there
            learn(.firstAnswer(tile: asked, got: frame.size, gaps: config.gaps.inner.size), at: now)
        }
        // It arrives after the session that sent the frame (it doesn't matter if another session is running)
        setObservedFrame(frame, updatesFocusBorder: true)
    }

    /// An app is expected to make the same of the same size every time. A window that doesn't isn't followed forever:
    /// every layout that moves it would ask for the next one. After a quiet second, it's followed again
    private static let maxLayoutRequestsAfterReadBack = 3
    private static let layoutRequestsAfterReadBackQuietInterval: Duration = .seconds(1)

    /// The layout that sent the frame didn't know the fit yet, or the window changed its mind: the windows are laid out
    /// again if that can move one of them. A window on the screen was put at its place by the job of its app (see
    /// ``TileFitting``), and windows are moved off each other only around a window that is bigger than its tile. So a
    /// window that only rounds the size of its tile doesn't cost a refresh session.
    ///
    /// Only a changed fit for a tile counts towards ``maxLayoutRequestsAfterReadBack``: the layout that the first fit
    /// asks for knows it. The tiles change many times a second while a key repeats a resize or a border is dragged,
    /// and the last fit counts
    @MainActor
    private func learn(_ fit: SizeFit, at now: ContinuousClock.Instant) {
        let known = self.fit(forTile: fit.tile)
        if known == fit { return }
        let wasBiggerThanTile = isBiggerThanTile
        remember(fit)
        guard lastAppliedLayoutPhysicalRect?.size == fit.tile, fit.size != (known ?? .assumed(fit.tile, gaps: fit.gaps)).size else { return }
        guard wasBiggerThanTile ||
            nodeWorkspace?.rootTilingContainer.allLeafWindowsRecursive
            .contains(where: { $0.lifeStatus.isInhabited && $0.isBiggerThanTile }) == true
        else { return }
        if known != nil {
            let inARow = layoutRequestsAfterReadBack
                .flatMap { now - $0.last < Self.layoutRequestsAfterReadBackQuietInterval ? $0.count : nil } ?? 0
            guard inARow < Self.maxLayoutRequestsAfterReadBack else { return }
            layoutRequestsAfterReadBack = (inARow + 1, now)
        }
        scheduleCancellableCompleteRefreshSession(.frameReadBack, scope: .layout) // Only the layout changes
    }

    /// A fitting, or the frame of a floating window (``FloatingFrame``), longer than this is logged as an error: the app was slow to answer its asks
    static let slowFitting: Duration = .milliseconds(100)

    /// A fitting that asked the window for another size than the first one (the first time it got a tile, or the app
    /// changed its mind) is logged with every ask. At the debug level (the text is made only while the log is streamed:
    /// a dragged border gives the window next to it a new tile many times a second), as a notice (kept: `log show` finds
    /// it) if it didn't get the window into its tile: it reaches into the gaps
    @MainActor
    private func logFitting(_ fitted: FittedFrame) {
        let negotiation = fitted.negotiation
        guard negotiation.askedAgain else { return }
        let fit = negotiation.fit
        if fit.width == .notSmaller || fit.height == .notSmaller {
            layoutLogger.notice("\(self.describe(fitted), privacy: .public): it reaches into the gaps")
        } else {
            layoutLogger.debug("\(self.describe(fitted), privacy: .public)") // An autoclosure: made only if it's logged
        }
        if fitted.duration > Self.slowFitting { perfLogger.error("slow size fitting: \(self.describe(fitted), privacy: .public)") }
    }

    @MainActor
    private func describe(_ fitted: FittedFrame) -> String {
        let negotiation = fitted.negotiation
        let fit = negotiation.fit
        let asks = negotiation.answers.lazy.map { "\($0.request.debugDescription) got \($0.got.debugDescription)" }.joined(separator: ", ")
        return "window \(windowId) of \(app.name ?? "?") in tile \(fit.tile.debugDescription): width \(fit.width), height \(fit.height) after \(negotiation.answers.count) asks (\(asks)) in \(fitted.duration.milliseconds) ms"
    }

    /// - Parameter frame: read from the window just now
    @MainActor
    final func observeFrame(_ frame: Rect) {
        frameGeneration &+= 1 // Newer than a read back that is under way
        setObservedFrame(frame, updatesFocusBorder: false) // Read by the layout, in a refresh session
    }

    @MainActor
    private func setObservedFrame(_ frame: Rect, updatesFocusBorder: Bool) {
        if frame == observedFrame { return }
        observedFrame = frame
        if updatesFocusBorder { FocusBorderController.shared.windowFrameDidChange(self) }
    }

    /// Use ``setAxFrame(_:_:readBack:fitting:)``
    ///
    /// - Parameter generation: to report the end of the job with, see ``frameJobDidEnd(_:generation:at:)``
    /// - Parameter readBack: the end of the job has what the window made of the frame (``FrameJobResult/readBack(_:_:floating:)``)
    /// - Parameter fitting: see ``TileFitting``, only with `readBack`
    @MainActor
    func sendAxFrame(_ topLeft: CGPoint?, _ size: CGSize?, generation: UInt, readBack: Bool, fitting: TileFitting?) { die("Not implemented") }

    /// Use ``setFloatingFrame(_:)``
    @MainActor
    func sendFloatingFrame(_ frame: FloatingFrame, generation: UInt) { die("Not implemented") }

    /// Use ``leaveOnTheScreen(_:)``
    /// - Parameter done: left when the window is there, or can't be put there
    @MainActor
    func sendPlaceAtQuit(_ place: PlaceAtQuit, _ monitors: [MonitorRects], _ done: DispatchGroup) { die("Not implemented") }
}

/// A frame that MarSpace sent to the window, and that nobody else changed since, as far as it's known
private struct SentFrame {
    var request: FrameRequest
    /// See `Window.frameGeneration`
    let generation: UInt
    /// Where the window is then: with the size that it's known to make of the request, corrected when the frame is read back
    var expected: Rect?
    /// The frame of a floating window: nobody else has it
    let floating: FloatingFrame?
    /// The job of the app is over. Until then, the window is somewhere else
    var isApplied = false
    /// The last report that came before the frame arrived, see `Window.followReport(_:at:)`
    var putOffReport: RefreshSessionEvent? = nil
}

/// How the job of the app that sets a frame ended
enum FrameJobResult: Sendable {
    /// An AX write failed (e.g. the app is busy), or the window is gone
    case notApplied
    /// Nothing was read back
    case applied
    /// - Parameter floating: the frame that a floating window was given
    case readBack(Rect, FittedFrame? = nil, floating: FloatingFrame? = nil)
}

/// Whose frame macOS reported, see `Window.followReport(_:at:)`
enum FrameReportOrigin {
    case ownFrame
    /// It came before the frame that is on its way
    case putOff
    case somebodyElse
}

private struct FrameRequest: Equatable {
    let topLeft: CGPoint?
    /// What the window was asked for, see `Window.expectedSize(of:)`
    let size: CGSize?

    /// Nothing of `frame` is left when the request arrives, or what it doesn't set is as expected already
    func willReplace(_ frame: Rect?, by expected: Rect) -> Bool {
        if topLeft != nil && size != nil { return true }
        guard let frame else { return false }
        return Rect(topLeft: topLeft == nil ? frame.topLeftCorner : expected.topLeftCorner, size: size == nil ? frame.size : expected.size).isAt(expected)
    }
}

enum MacosWindowNativeState: Sendable {
    case normal
    case nativeMinimized
    case nativeFullscreen
}

/// What the user asks MarSpace for, see `Window.askForNativeState(_:)`
enum NativeStateRequest: Equatable {
    case fullscreen(Bool)
    case minimized(Bool)

    var attribute: Ax.WritableAttrImpl<Bool> {
        switch self {
            case .fullscreen: Ax.isFullscreenAttr
            case .minimized: Ax.minimizedAttr
        }
    }

    var value: Bool {
        switch self {
            case .fullscreen(let value), .minimized(let value): value
        }
    }
}

enum LayoutReason: Equatable {
    case standard
    /// Reason for the cur temp layout is macOS native fullscreen, minimize, or hide
    case macos(prevParentKind: WindowParentCases.Kind)
}

extension Window {
    var isFloating: Bool { // todo drop. It will be a source of bugs when sticky is introduced
        switch windowParentCases {
            case .floatingWindowsContainer: true
            case .macosFullscreenWindowsContainer: false
            case .macosHiddenAppsWindowsContainer: false
            case .macosMinimizedWindowsContainer: false
            case .macosPopupWindowsContainer: false
            case .tilingContainer: false
            case nil: false
        }
    }

    @discardableResult
    @MainActor
    func bindAsFloatingWindow(to workspace: Workspace) -> BindingData? {
        bind(to: workspace.floatingWindowsContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }

    func asMacWindow() -> MacWindow { self as! MacWindow }
}

/// What a floating window is on its own account: pinned, popped out. A binding as a tile ends it (see
/// ``Window/bind(to:adaptiveWeight:index:)``): a window that is a tile only for a moment gets it back (the focus commands
/// see the floating windows as tiles, a restore of a tree puts them at their places in it)
struct FloatingOwnState {
    fileprivate let isPinned: Bool
    fileprivate let poppedOut: PoppedOutOrigin?
}

extension Window {
    var floatingOwnState: FloatingOwnState {
        get { FloatingOwnState(isPinned: isPinned, poppedOut: poppedOut) }
        set {
            isPinned = newValue.isPinned
            poppedOut = newValue.poppedOut
        }
    }
}

extension Window {
    /// What a change of the tree and a layout can change of the window besides its node (see `tryOut`)
    struct PlaceState {
        fileprivate let lifeStatus: WindowLifeStatus
        fileprivate let isFullscreen: Bool
        fileprivate let isParkedOffTheScreen: Bool
        fileprivate let floatingOwnState: FloatingOwnState
        fileprivate let dwindleSplitAnchor: TreeNode?
        fileprivate let tilingSlot: TilingSlot?
        fileprivate let isFloatedByWorkspaceLayout: Bool
        fileprivate let tiledOnFloatingWorkspace: Workspace?
        fileprivate let floatingFrameToApply: FloatingFrame?
        fileprivate let floatingFrameOfWorkspaceLayout: Rect?
    }

    var placeState: PlaceState {
        PlaceState(
            lifeStatus: lifeStatus,
            isFullscreen: isFullscreen,
            isParkedOffTheScreen: isParkedOffTheScreen,
            floatingOwnState: floatingOwnState,
            dwindleSplitAnchor: dwindleSplitAnchor,
            tilingSlot: tilingSlot,
            isFloatedByWorkspaceLayout: isFloatedByWorkspaceLayout,
            tiledOnFloatingWorkspace: tiledOnFloatingWorkspace,
            floatingFrameToApply: floatingFrameToApply,
            floatingFrameOfWorkspaceLayout: floatingFrameOfWorkspaceLayout,
        )
    }

    func restore(_ state: PlaceState) {
        lifeStatus = state.lifeStatus
        isFullscreen = state.isFullscreen
        isParkedOffTheScreen = state.isParkedOffTheScreen
        floatingOwnState = state.floatingOwnState
        dwindleSplitAnchor = state.dwindleSplitAnchor
        tilingSlot = state.tilingSlot
        isFloatedByWorkspaceLayout = state.isFloatedByWorkspaceLayout
        tiledOnFloatingWorkspace = state.tiledOnFloatingWorkspace
        floatingFrameToApply = state.floatingFrameToApply
        floatingFrameOfWorkspaceLayout = state.floatingFrameOfWorkspaceLayout
    }
}

extension Array where Element: Window {
    /// The windows that are gone, by why. See ``Window/wentOnRequest(_:)``
    /// - Parameter blindness: only read if the user asked for one of them
    @MainActor
    func splitByCloseRequest(_ blindness: () -> BlindPeriods.Snapshot) -> (onRequest: [Element], others: [Element]) {
        guard contains(where: { $0.closeRequestEpoch != nil }) else { return ([], self) }
        let blindness = blindness()
        return (filter { $0.wentOnRequest(blindness) }, filter { !$0.wentOnRequest(blindness) })
    }
}
