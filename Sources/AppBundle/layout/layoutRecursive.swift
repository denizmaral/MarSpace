import AppKit
import Common

extension Workspace {
    @MainActor
    func layoutWorkspace() async throws { // todo revisit API
        if isEffectivelyEmpty { return }
        let rect = rootTilingRect
        try await layoutRecursive(rect.topLeftCorner, width: rect.width, height: rect.height, virtual: tilingRectPaddedByOuterGaps, LayoutContext(self, sendsNothing: false))
    }

    /// The sizes of the tiles of the tiling windows, laid out as if the workspace was shown. While the workspace isn't
    /// shown, its windows wait in a corner of the screen with these sizes (see `Window.hideInCorner`): showing it only
    /// moves them, and a window that went to the workspace meanwhile, or that MarSpace found there when it started (it
    /// had the size that it had when the previous run first saw it), isn't resized when it's shown.
    ///
    /// Sends nothing
    @MainActor
    func tileSizesWhileHidden() -> [Window: CGSize] {
        Dictionary(framesOfTheLayout().map { ($0.window, $0.size) }, uniquingKeysWith: { _, last in last })
    }

    /// The tiles of the tiling windows that are on the screen, as a layout gives them now: for a change of the tree that is
    /// tried (see `tryOut`). Sends nothing, but records the rects like a layout
    @MainActor
    func tilesOnTheScreen() -> [Window: Rect] {
        Dictionary(framesOfTheLayout().lazy.filter { !$0.isParked }.map { ($0.window, $0.tile) }, uniquingKeysWith: { _, last in last })
    }

    /// The tiles of all tiling windows, on the screen or not. A column that is off the screen of a scrolling workspace is at its
    /// place on the strip, beyond the edge of the screen. To be tried (see `tryOut`), like ``tilesOnTheScreen()``
    @MainActor
    func tilesOnTheStrip() -> [Window: Rect] {
        Dictionary(framesOfTheLayout().map { ($0.window, $0.tile) }, uniquingKeysWith: { _, last in last })
    }

    /// Lays out the tiling tree as if the workspace was shown. Sends nothing, but records the rects like a layout
    @MainActor
    private func framesOfTheLayout() -> [TiledWindowFrame] {
        if isEffectivelyEmpty { return [] }
        let rect = rootTilingRect
        var frames: [TiledWindowFrame] = []
        _ = rootTilingContainer.layoutTiling(
            rect.topLeftCorner,
            width: rect.width,
            height: rect.height,
            virtual: tilingRectPaddedByOuterGaps,
            LayoutContext(self, sendsNothing: true),
            &frames,
        )
        return frames
    }

    /// The part of the monitor for the tiling windows: without the gaps at the screen edges. A single tiling window gets
    /// the whole monitor with "no gaps around a single window" (``Gaps/noneAroundSingleWindow``): there is nothing to tell apart. Not a column that
    /// doesn't fill the screen: the empty part is around it, and it stays where it is when the second one opens
    @MainActor
    var tilingRectPaddedByOuterGaps: Rect {
        config.gaps.noneAroundSingleWindow && rootTilingContainer.hasSingleInhabitedWindow &&
            (rootTilingContainer.layout != .scrolling || config.columnsFillTheScreen)
            ? workspaceMonitorInfo.visibleRect
            : workspaceMonitorInfo.visibleRectPaddedByOuterGaps
    }

    /// The rect that the layout gives the root tiling container
    @MainActor
    var rootTilingRect: Rect {
        let rect = tilingRectPaddedByOuterGaps
        // If monitors are aligned vertically and the monitor below has smaller width, then macOS may not allow the
        // window on the upper monitor to take full width. rect.height - 1 resolves this problem
        // But I also faced this problem in monitors horizontal configuration. ¯\_(ツ)_/¯
        return Rect(topLeftX: rect.topLeftX, topLeftY: rect.topLeftY, width: rect.width, height: rect.height - 1)
    }
}

extension TreeNode {
    @MainActor
    fileprivate func layoutRecursive(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        let physicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        switch nodeCases {
            case .monitor(let it):
                try await it.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate()
                    .layoutRecursive(point, width: width, height: height, virtual: virtual, context)
            case .workspacesContainer: die()
            case .workspace(let workspace):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                var frames: [TiledWindowFrame] = []
                _ = workspace.rootTilingContainer.layoutTiling(point, width: width, height: height, virtual: virtual, context, &frames)
                var slides: [ScrollAnimation.Slide] = []
                for frame in frames {
                    let fitting = frame.fitting(context.gaps.inner.size)
                    let tile = fitting.topLeft(for: frame.fit)
                    let request = frame.fit.isSettled ? frame.fit.request : frame.size
                    // A column off the screen waits in a corner: it isn't fitted there (see SizeFit.Axis.unsearched)
                    let (topLeft, finalFitting) = if frame.isParked, let screen = context.scrollingScreen {
                        (frame.window.topLeftHidden(in: screen.hideCorner, width: frame.fit.size.width, of: screen.visibleRect), TileFitting?.none)
                    } else {
                        (tile, fitting)
                    }
                    if let delta = frame.animationDelta {
                        slides.append(ScrollAnimation.Slide(window: frame.window, from: tile + delta, to: tile, size: request, final: topLeft, fitting: finalFitting))
                    } else if !ScrollAnimation.isSliding(frame.window, to: topLeft, size: request) {
                        frame.window.setAxFrame(topLeft, request, fitting: finalFitting) // Somewhere else now: it ends a slide
                    }
                }
                if !slides.isEmpty { ScrollAnimation.start(slides) }
                try await workspace.floatingWindowsContainer.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
            case .floatingWindowsContainer(let container):
                let windows = container.children.filterIsInstance(of: Window.self)
                // todo make it parallel among different workspaces. Get rid of 'try await'
                let rects = try await windows.mapConcurrently { try await $0.getAxRect(.cancellable) } // Probably not idempotent
                for (window, windowRect) in zip(windows, rects) {
                    window.lastAppliedLayoutPhysicalRect = nil
                    window.lastAppliedLayoutVirtualRect = nil
                    window.isParkedOffTheScreen = false
                    if let windowRect { window.observeFrame(windowRect) }
                    if window.isFullscreen { // Once: it's a frame like any other of a floating window
                        window.floatingFrameToApply = FloatingFrame(window.fullscreenRect(context), on: context.visibleRect)
                        window.isFullscreen = false
                    }
                    // The size that it goes back to when it's made floating again, and when MarSpace quits
                    if !window.applyFloatingFrame() {
                        if let windowRect {
                            window.lastFloatingSize = windowRect.size
                            window.isShownFloating(at: windowRect)
                        }
                        window.layoutFloatingWindow(context, windowRect)
                    }
                }
            case .window, .tilingContainer: die("The tiling tree is laid out by layoutTiling")
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return // Nothing to do for weirdos
        }
    }

    /// Gives the node of the tiling tree its tile, and collects the frames of its windows in `frames`: a container may
    /// still move them (see ``TilingContainer/layoutTiles(_:width:height:virtual:_:_:)``), they are sent afterwards
    ///
    /// - Returns: how far the windows of the node reach beyond the end of its tile (right, bottom), as far as it's known
    ///   (see ``Window/size(inTile:)``). Exactly 0 where they fill it, negative where all of them leave a part of it
    ///   free, positive where a window refuses to be as small as its tile. As if every window was at the start of its
    ///   tile: a window that rounds the size of its tile is centered on it only where no container moves it (see
    ///   ``TiledWindowFrame/centersX``)
    @MainActor
    fileprivate func layoutTiling(
        _ point: CGPoint,
        width: CGFloat,
        height: CGFloat,
        virtual: Rect,
        _ context: LayoutContext,
        _ frames: inout [TiledWindowFrame],
    ) -> CGSize {
        let physicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        switch tilingTreeNodeCasesOrDie() {
            case .window(let window):
                window.isParkedOffTheScreen = false // Unless its column is off the screen, see layoutScrolling
                if window.windowId == currentlyManipulatedWithMouseWindowId { return .zero } // Its size follows the mouse
                lastAppliedLayoutVirtualRect = virtual
                if window.isFullscreen && window == context.workspace.rootTilingContainer.windowThatFillsTheWorkspace {
                    lastAppliedLayoutPhysicalRect = nil
                    if context.sendsNothing { // The containers don't move it
                        let rect = window.fullscreenRect(context)
                        frames.append(TiledWindowFrame(window: window, topLeft: rect.topLeftCorner, size: rect.size, fit: .assumed(rect.size, gaps: context.gaps.inner.size), known: nil, minOffset: .zero))
                    } else {
                        window.layoutFullscreen(context)
                    }
                    return .zero
                }
                lastAppliedLayoutPhysicalRect = physicalRect
                window.isFullscreen = false
                let tile = CGSize(width: width, height: height)
                let known = window.fit(forTile: tile)
                let fit = known ?? .assumed(tile, gaps: context.gaps.inner.size)
                frames.append(TiledWindowFrame(window: window, topLeft: point, size: tile, fit: fit, known: known, minOffset: context.minOffset(onTile: physicalRect)))
                let size = fit.size
                return CGSize(width: size.width - tile.width, height: size.height - tile.height)
            case .tilingContainer(let container):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                return switch container.layout {
                    case .tiles: container.layoutTiles(point, width: width, height: height, virtual: virtual, context, &frames)
                    case .accordion: container.layoutAccordion(point, width: width, height: height, virtual: virtual, context, &frames)
                    case .scrolling where context.scrollingScreen == nil: // MarSpace is disabled
                        container.layoutTiles(point, width: width, height: height, virtual: virtual, context, &frames)
                    case .scrolling: container.layoutScrolling(point, width: width, height: height, virtual: virtual, context, &frames)
                }
        }
    }
}

/// The frame of a tiling window in the layout that is being computed: its tile, and how far a container moved it
private struct TiledWindowFrame {
    let window: Window
    let topLeft: CGPoint
    let size: CGSize
    var tile: Rect { Rect(topLeftX: topLeft.x, topLeftY: topLeft.y, width: size.width, height: size.height) }
    /// What the window makes of its tile, as far as it's known (see ``SizeFit``)
    let fit: SizeFit
    /// nil if nothing is known: `fit` assumes that the window takes its tile
    let known: SizeFit?
    /// See ``TileFitting/minOffset``
    let minOffset: CGPoint
    /// A window that rounds the size of its tile is centered on it (see ``SizeFit/centering``), except along the
    /// orientation of a container that moves its windows off each other: the shifts are from the starts of the tiles
    var centersX = true
    var centersY = true
    var shift: CGPoint = .zero
    /// The window is in a column of a scrolling workspace that is off the screen: it waits in a corner of the screen with
    /// the size of its tile (see ``Layout/scrolling``)
    var isParked = false
    /// The screen slides along the strip of a scrolling workspace: the window comes from its frame moved by this (see
    /// ``ScrollAnimation``)
    var animationDelta: CGPoint? = nil

    /// What the frame job needs to fit the window into its tile, on the thread of its app
    @MainActor
    func fitting(_ gaps: CGSize) -> TileFitting {
        TileFitting(
            tile: size,
            origin: topLeft + shift,
            gaps: gaps,
            centersX: centersX,
            centersY: centersY,
            minOffset: minOffset,
            known: known,
            searches: window.searchesFit(inTile: size),
        )
    }

    /// Not centered along `orientation`
    mutating func stopCentering(along orientation: Orientation) {
        switch orientation {
            case .h: centersX = false
            case .v: centersY = false
        }
    }
}

/// A child of a tiles container, along the orientation of the container
private struct ChildSpan {
    let tileLength: CGFloat
    /// How far its windows reach beyond the end of its tile, see ``TreeNode/layoutTiling(_:width:height:virtual:_:_:)``
    let excess: CGFloat
    /// Its windows in the frames of the layout
    let frames: Range<Int>
}

extension CGSize {
    func along(_ orientation: Orientation) -> CGFloat { orientation == .h ? width : height }

    fileprivate init(along orientation: Orientation, _ along: CGFloat, across: CGFloat) {
        self = orientation == .h ? CGSize(width: along, height: across) : CGSize(width: across, height: along)
    }
}

extension TilingContainer {
    /// Exactly one window that is there (see ``WindowLifeStatus``), however deep
    fileprivate var hasSingleInhabitedWindow: Bool { inhabitedWindowCount(upTo: 2) == 1 }

    private func inhabitedWindowCount(upTo limit: Int) -> Int {
        var count = 0
        for child in children where count < limit {
            switch child.tilingTreeNodeCasesOrDie() {
                case .window(let window): count += window.lifeStatus.isInhabited ? 1 : 0
                case .tilingContainer(let container): count += container.inhabitedWindowCount(upTo: limit - count)
            }
        }
        return count
    }
}

extension TilingContainer {
    /// Of a root container: the tile in the fullscreen of MarSpace, over all others. The last used one: one that was left for another tile
    /// isn't fullscreen anymore (its next layout ends it)
    @MainActor
    var windowThatFillsTheWorkspace: Window? { mostRecentWindowRecursive?.takeIf(\.isFullscreen) }
}

private struct LayoutContext {
    let workspace: Workspace
    let gaps: Gaps
    /// Of the monitor of the workspace
    let visibleRect: Rect
    /// The layout only gives the windows their tiles, and sends nothing: the workspace isn't shown, its windows are in a
    /// corner of the screen (see ``Workspace/tileSizesWhileHidden()``), or a drop of a dragged window is tried (see
    /// ``Workspace/tilesOnTheScreen()``)
    let sendsNothing: Bool
    /// The screen of a scrolling workspace (see ``Layout/scrolling``), nil for other workspaces
    let scrollingScreen: ScrollingScreen?

    @MainActor
    init(_ workspace: Workspace, sendsNothing: Bool) {
        self.workspace = workspace
        self.gaps = config.gaps
        self.visibleRect = workspace.workspaceMonitorInfo.visibleRect
        self.sendsNothing = sendsNothing
        let root = workspace.rootTilingContainer
        // While MarSpace is disabled, every window is on the screen: the columns share it like tiles
        self.scrollingScreen = root.layout == .scrolling && EngineState.shared.isEnabled
            ? ScrollingScreen(workspace.workspaceMonitorInfo, root.orientation)
            : nil
    }

    /// The least offset of a window from `tile` (see ``TileFitting/minOffset``): not out of the screen where the tile is
    /// at its edge (the outer gaps are smaller than half of the difference)
    func minOffset(onTile tile: Rect) -> CGPoint {
        CGPoint(x: min(0, visibleRect.topLeftX - tile.topLeftX), y: min(0, visibleRect.topLeftY - tile.topLeftY))
    }
}

/// Where the columns of a scrolling workspace that are off the screen go
private struct ScrollingScreen {
    let visibleRect: Rect
    /// The columns that are off the screen wait in this corner, like the windows of the workspaces that aren't shown
    let hideCorner: OptimalHideCorner
    /// A column can reach beyond the edge of the screen where the strip starts (left, top), or ends (right, bottom), when
    /// no other monitor is behind the edge (it would show the column there). The top edge never: macOS keeps windows
    /// below the menu bar
    let isStartEdgeFree: Bool
    let isEndEdgeFree: Bool

    @MainActor
    init(_ monitor: MonitorInfo, _ orientation: Orientation) {
        let monitors = globalUnsortedMonitorInfos
        let rect = monitor.rect
        visibleRect = monitor.visibleRect
        hideCorner = optimalHideCorner(of: monitor, among: monitors)
        func isFree(_ band: Rect) -> Bool {
            !monitors.contains { other in
                other.position != monitor.position &&
                    other.rect.minX < band.maxX && band.minX < other.rect.maxX &&
                    other.rect.minY < band.maxY && band.minY < other.rect.maxY
            }
        }
        switch orientation {
            case .h:
                isStartEdgeFree = isFree(Rect(topLeftX: rect.minX - rect.width, topLeftY: rect.minY, width: rect.width, height: rect.height))
                isEndEdgeFree = isFree(Rect(topLeftX: rect.maxX, topLeftY: rect.minY, width: rect.width, height: rect.height))
            case .v:
                isStartEdgeFree = false
                isEndEdgeFree = isFree(Rect(topLeftX: rect.minX, topLeftY: rect.maxY, width: rect.width, height: rect.height))
        }
    }
}

extension Window {
    @MainActor
    fileprivate func layoutFloatingWindow(_ context: LayoutContext, _ windowRect: Rect?) {
        let workspace = context.workspace
        let currentMonitor = windowRect?.center.monitorApproximation
        if let currentMonitor, let windowRect, workspace != currentMonitor.visibleWorkspace {
            setAxFrame(windowRect.moved(from: currentMonitor.visibleRect, to: workspace.workspaceMonitorInfo.visibleRect).topLeftCorner, nil)
        }
    }

    @MainActor
    fileprivate func layoutFullscreen(_ context: LayoutContext) {
        let rect = fullscreenRect(context)
        setAxFrame(rect.topLeftCorner, rect.size)
    }

    @MainActor
    fileprivate func fullscreenRect(_ context: LayoutContext) -> Rect {
        noOuterGapsInFullscreen
            ? context.workspace.workspaceMonitorInfo.visibleRect
            : context.workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps
    }
}

extension TilingContainer {
    /// Every child gets its share of the container, its tile (see ``proportionalLengths(_:total:)``). The tiles don't
    /// depend on what the windows make of them, but a window can refuse the size of its tile: App Store is at least 1000
    /// wide and covers a part of the next tile, System Settings is at most 740 wide and leaves a part of its tile free.
    /// If the children fit into the container as they are, they are moved off each other (see
    /// ``packingShifts(_:gap:)``). A window that rounds the size of its tile up (Terminal takes whole lines and
    /// characters) is asked for less until it fits into it (see ``SizeFit``): it doesn't cover the gaps.
    ///
    /// A window that only rounds the size of its tile is centered on it (see ``SizeFit/centering``), except along
    /// the orientation of a container whose children are moved off each other: they are next to each other then, at the
    /// gap
    @MainActor
    fileprivate func layoutTiles(
        _ point: CGPoint,
        width: CGFloat,
        height: CGFloat,
        virtual: Rect,
        _ context: LayoutContext,
        _ frames: inout [TiledWindowFrame],
    ) -> CGSize {
        var point = point
        var virtualPoint = virtual.topLeftCorner

        let inhabitedChildren = inhabitedChildren
        guard let lastIndex = inhabitedChildren.indices.last else { return .zero }
        // The weights are proportions, the layout doesn't change them (see TilingContainer.proportionalLengths)
        let total = orientation == .h ? width : height
        lastLayoutLength = total
        let lengths = proportionalLengths(inhabitedChildren, total: total)
        let rawGap = context.gaps.inner.get(orientation).toDouble()

        var spans: [ChildSpan] = []
        spans.reserveCapacity(inhabitedChildren.count)
        var excessAcross = -CGFloat.infinity
        for (i, child) in inhabitedChildren.enumerated() {
            let length = lengths[i]
            // Gaps. Consider 4 cases:
            // 1. Multiple children. Layout first child
            // 2. Multiple children. Layout last child
            // 3. Multiple children. Layout child in the middle
            // 4. Single child   let rawGap = gaps.inner.get(orientation).toDouble()
            let gap = rawGap - (i == 0 ? rawGap / 2 : 0) - (i == lastIndex ? rawGap / 2 : 0)
            let tileLength = length - gap
            let firstFrame = frames.count
            let excess = child.layoutTiling(
                i == 0 ? point : point.addingOffset(orientation, rawGap / 2),
                width: orientation == .h ? tileLength : width,
                height: orientation == .v ? tileLength : height,
                virtual: Rect(
                    topLeftX: virtualPoint.x,
                    topLeftY: virtualPoint.y,
                    width: orientation == .h ? length : width,
                    height: orientation == .v ? length : height,
                ),
                context,
                &frames,
            )
            spans.append(ChildSpan(tileLength: tileLength, excess: excess.along(orientation), frames: firstFrame ..< frames.count))
            excessAcross = max(excessAcross, excess.along(orientation.opposite))
            virtualPoint = virtualPoint.addingOffset(orientation, length)
            point = point.addingOffset(orientation, length)
        }

        let shifts = Self.packingShifts(spans, gap: rawGap)
        // The children reach beyond the end of the container as far as the last one beyond the end of its tile, or one
        // before it beyond the tiles after it
        var excessAlong = -CGFloat.infinity
        var distanceToEnd: CGFloat = 0 // From the end of the tile of the child to the end of the container
        for (i, span) in spans.enumerated().reversed() {
            let shift = shifts?[i] ?? 0
            if shifts != nil {
                for frame in span.frames {
                    frames[frame].shift = frames[frame].shift.addingOffset(orientation, shift)
                    frames[frame].stopCentering(along: orientation)
                }
            }
            excessAlong = max(excessAlong, shift + span.excess - distanceToEnd)
            distanceToEnd += span.tileLength + rawGap
        }
        return CGSize(along: orientation, excessAlong, across: excessAcross)
    }

    /// How far every child of a tiles container moves along the orientation of the container, so that no child covers
    /// another one and none reaches out of the container. A child moves as little as possible, and only because of a
    /// sibling: next to the one before it if that one reaches into its tile, and back if the ones after it need the room.
    ///
    /// The tiles and the gaps between them fill the container. So the children fit into it if the free parts of the
    /// tiles make up for the parts that reach beyond them. It's computed from the excesses alone (see
    /// ``ChildSpan/excess``), which are exactly 0 for windows that fill their tiles: they never move by a rounding error.
    ///
    /// - Parameter gap: between two children
    /// - Returns: nil if no child moves: no child covers a part of the tile after it (one that reaches only into the
    ///   gap covers nothing: Terminal snaps to its character grid), or the children don't fit into the container. Then
    ///   they overlap wherever they are, and they stay at their tiles
    private static func packingShifts(_ spans: [ChildSpan], gap: CGFloat) -> [CGFloat]? {
        guard spans.contains(where: { $0.excess > gap }), spans.reduce(0, { $0 + $1.excess }) <= 0 else { return nil }
        var shifts = [CGFloat](repeating: 0, count: spans.count)
        // After the end of the child before it
        for i in spans.indices.dropFirst() {
            shifts[i] = max(0, shifts[i - 1] + spans[i - 1].excess)
        }
        // Before the start of the child after it, and the last child before the end of the container
        var limit = -spans[spans.count - 1].excess
        for i in spans.indices.reversed() {
            shifts[i] = min(shifts[i], limit)
            if i > 0 { limit = shifts[i] - spans[i - 1].excess }
        }
        return shifts
    }

    /// The children lie on top of each other on purpose: none is moved
    @MainActor
    fileprivate func layoutAccordion(
        _ point: CGPoint,
        width: CGFloat,
        height: CGFloat,
        virtual: Rect,
        _ context: LayoutContext,
        _ frames: inout [TiledWindowFrame],
    ) -> CGSize {
        let inhabitedChildren = inhabitedChildren

        guard let mruIndex: Int = mostRecentInhabitedChild?.ownIndex(in: .inhabitedOnly) else { return .zero }
        var excessAlong = -CGFloat.infinity
        var excessAcross = -CGFloat.infinity
        for (index, child) in inhabitedChildren.enumerated() {
            let padding = CGFloat(config.accordionPadding)
            let (lPadding, rPadding): (CGFloat, CGFloat) = switch index {
                case 0 where inhabitedChildren.count == 1: (0, 0)
                case 0:                                (0, padding)
                case inhabitedChildren.indices.last:   (padding, 0)
                case mruIndex - 1:                     (0, 2 * padding)
                case mruIndex + 1:                     (2 * padding, 0)
                default:                               (padding, padding)
            }
            let excess = switch orientation {
                case .h:
                    child.layoutTiling(
                        point + CGPoint(x: lPadding, y: 0),
                        width: width - rPadding - lPadding,
                        height: height,
                        virtual: virtual,
                        context,
                        &frames,
                    )
                case .v:
                    child.layoutTiling(
                        point + CGPoint(x: 0, y: lPadding),
                        width: width,
                        height: height - lPadding - rPadding,
                        virtual: virtual,
                        context,
                        &frames,
                    )
            }
            // The tile of the child ends `rPadding` before the end of the accordion
            excessAlong = max(excessAlong, excess.along(orientation) - rPadding)
            excessAcross = max(excessAcross, excess.along(orientation.opposite))
        }
        return CGSize(along: orientation, excessAlong, across: excessAcross)
    }
}

extension TilingContainer {
    /// The columns of a scrolling workspace (see ``Layout/scrolling``): side by side on a strip, the screen shows the part
    /// of it with the most recent column. A column that is partly off the screen reaches beyond the edge of the screen
    /// if no other monitor is behind it, otherwise it's squeezed into the part that is on the screen. A column that is
    /// off the screen waits in a corner of the screen with its size, like the windows of a workspace that isn't shown
    @MainActor
    fileprivate func layoutScrolling(
        _ point: CGPoint,
        width: CGFloat,
        height: CGFloat,
        virtual: Rect,
        _ context: LayoutContext,
        _ frames: inout [TiledWindowFrame],
    ) -> CGSize {
        let columns = inhabitedChildren
        guard !columns.isEmpty, let screen = context.scrollingScreen else { return .zero }
        let screenLength = orientation == .h ? width : height
        let gap = context.gaps.inner.get(orientation).toDouble()
        let stripLength = scrollingStripLength(screen: screenLength)
        let wasLaidOut = lastLayoutLength != nil // The windows are where the previous offset put them
        lastLayoutLength = stripLength
        let strip = ScrollingStrip(
            lengths: childLengths(columns, total: stripLength), screen: screenLength, gap: gap,
            centersFocusedColumn: config.centersFocusedColumn, fillsTheScreen: config.columnsFillTheScreen,
        )
        let focused = mostRecentInhabitedChild.flatMap { columns.firstIndex(of: $0) } ?? 0
        let previousOffset = scrollOffset
        func placements(_ offset: CGFloat) -> [ScrollingColumnPlacement] {
            strip.placements(offset: offset, isStartEdgeFree: screen.isStartEdgeFree, isEndEdgeFree: screen.isEndEdgeFree)
        }
        // The user only moved the mouse into the column: the columns stay where they are, or the mouse would be over another one. Not if another column was
        // closed or resized meanwhile, and took this one off the screen
        let isHovered = columns[focused].mostRecentWindowRecursive?.isHoveredOnly == true
        let keptOffset = strip.limited(previousOffset)
        if isHovered && !placements(keptOffset)[focused].span.isParked {
            scrollOffset = keptOffset
        } else {
            scrollOffset = strip.offset(showing: focused, from: previousOffset)
        }
        let placements = placements(scrollOffset)
        // The screen slides along the strip (see ScrollAnimation). Not where another monitor is behind an edge: the
        // windows that slide off the screen would be seen there
        let previousPlacements = wasLaidOut && !context.sendsNothing && config.animatesScrolling && abs(scrollOffset - previousOffset) >= 1 &&
            screen.isStartEdgeFree && screen.isEndEdgeFree
            ? strip.placements(offset: previousOffset, isStartEdgeFree: true, isEndEdgeFree: true)
            : nil

        var excessAcross = -CGFloat.infinity
        for (i, (column, placement)) in zip(columns, placements).enumerated() {
            let (start, length, isParked) = placement.span
            let firstFrame = frames.count
            defer {
                // From where the previous offset put it. A column that is off the screen before and after stays there
                if let previous = previousPlacements?[i].span, !(previous.isParked && isParked) {
                    let delta = CGPoint(x: 0, y: 0).addingOffset(orientation, previous.start - start)
                    for frame in firstFrame ..< frames.count { frames[frame].animationDelta = delta }
                }
            }
            let excess = column.layoutTiling(
                point.addingOffset(orientation, start),
                width: orientation == .h ? length : width,
                height: orientation == .v ? length : height,
                virtual: Rect(
                    topLeftX: orientation == .h ? point.x + start - gap / 2 : virtual.topLeftX,
                    topLeftY: orientation == .v ? point.y + start - gap / 2 : virtual.topLeftY,
                    width: orientation == .h ? length + gap : virtual.width,
                    height: orientation == .v ? length + gap : virtual.height,
                ),
                context,
                &frames,
            )
            if isParked {
                for frame in firstFrame ..< frames.count {
                    frames[frame].isParked = true
                    frames[frame].window.isParkedOffTheScreen = true
                }
                column.forgetAppliedLayoutRecursive() // Nothing of it is on the screen: not a target of the mouse
            } else {
                excessAcross = max(excessAcross, excess.along(orientation.opposite))
            }
        }
        // The strip is as long as the columns want, nothing reaches beyond its end
        return CGSize(along: orientation, 0, across: excessAcross)
    }
}

extension TreeNode {
    @MainActor
    fileprivate func forgetAppliedLayoutRecursive() {
        lastAppliedLayoutPhysicalRect = nil
        lastAppliedLayoutVirtualRect = nil
        for child in children { child.forgetAppliedLayoutRecursive() }
    }
}

/// Where a column of a scrolling container goes along the orientation, from the start of the screen
enum ScrollingColumnPlacement: Equatable {
    /// On the screen, or partly beyond an edge of it
    case tile(start: CGFloat, length: CGFloat)
    /// Off the screen: it waits in a corner of the screen, with the size of its tile
    case parked(start: CGFloat, length: CGFloat)

    fileprivate var span: (start: CGFloat, length: CGFloat, isParked: Bool) {
        switch self {
            case .tile(let start, let length): (start, length, false)
            case .parked(let start, let length): (start, length, true)
        }
    }
}

/// The columns of a scrolling container on their strip (see ``Layout/scrolling``). A column is its tile and half a gap on
/// each side, so the strip shows `screen` and a gap: the gaps at the ends of the strip are off the screen. Columns that
/// fit on the screen and fill it are laid out like tiles
struct ScrollingStrip {
    /// Of the columns, with their gaps
    let lengths: [CGFloat]
    let screen: CGFloat
    let gap: CGFloat
    /// ``Config/centersFocusedColumn``
    var centersFocusedColumn = false
    /// ``Config/columnsFillTheScreen``: nothing of the screen is left empty, as far as there are columns
    var fillsTheScreen = true

    /// The part of the strip that the screen shows
    private var visible: CGFloat { screen + gap }

    /// The offset that shows the column at `index`: in the middle of the screen, or whole and as close to `previous` as possible (the screen moves only
    /// as far as needed)
    func offset(showing index: Int, from previous: CGFloat) -> CGFloat {
        var offset = previous
        if lengths.indices.contains(index) {
            let start = lengths[..<index].reduce(0, +)
            let end = start + lengths[index]
            if centersFocusedColumn {
                offset = (start + end - visible) / 2
            } else {
                if start < offset { offset = start }
                if end > offset + visible { offset = end - visible }
            }
        }
        return limited(offset)
    }

    /// Never beyond the ends of the strip, where nothing is. The exception is a column in the middle of a screen that isn't filled: the first and the last one
    /// are there too, with nothing beside them
    func limited(_ offset: CGFloat) -> CGFloat {
        if centersFocusedColumn && !fillsTheScreen { return offset }
        return offset.coerce(in: 0 ... max(0, lengths.reduce(0, +) - visible))
    }

    /// - Parameter isStartEdgeFree: a column can reach beyond the edge of the screen where the strip starts: no monitor is
    ///   behind it. Otherwise a column that is partly off the screen there is squeezed into the part that is on the
    ///   screen, if that's at least a third of it
    func placements(offset: CGFloat, isStartEdgeFree: Bool, isEndEdgeFree: Bool) -> [ScrollingColumnPlacement] {
        var result: [ScrollingColumnPlacement] = []
        result.reserveCapacity(lengths.count)
        var position = -offset
        for length in lengths {
            let tile = max(length - gap, 0)
            let start = position
            let end = start + tile
            position += length
            if start >= -0.5 && end <= screen + 0.5 {
                result.append(.tile(start: start, length: tile))
                continue
            }
            let visibleStart = max(start, 0)
            let visibleLength = min(end, screen) - visibleStart
            let isCutAtStart = start < 0
            if visibleLength <= 0 {
                result.append(.parked(start: start, length: tile))
            } else if isCutAtStart ? isStartEdgeFree : isEndEdgeFree {
                result.append(.tile(start: start, length: tile))
            } else if visibleLength * 3 >= tile {
                result.append(.tile(start: visibleStart, length: visibleLength))
            } else {
                result.append(.parked(start: start, length: tile))
            }
        }
        return result
    }
}
