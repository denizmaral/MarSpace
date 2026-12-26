import AppKit
import Common

/// Where a tiling window that is dragged with the mouse goes when the mouse button is released: on the screen (see ``WindowDrag``), or on a picture
/// of its workspace or of another one (see ``DeskAction/placeWindow(_:_:)``)
enum WindowDrop: Equatable {
    /// The two windows trade places
    case swap(Window)
    /// Next to the window, on that side: the dragged window takes half of the tile of the window. In a container along
    /// that side the window gives half of its weight (and takes it back when the dragged window leaves again, like a
    /// dwindle split), otherwise the two windows share its tile in a new container. On a scrolling workspace the left and
    /// the right side make a column of its own next to the column of the window
    case beside(Window, CardinalDirection)
    /// Along the whole edge of the workspace: a column at the left or the right, a row at the top or the bottom
    case edge(Workspace, CardinalDirection)
    /// The whole workspace, which has no tiling windows: another one than that of the window
    case into(Workspace)
}

extension WindowDrop {
    /// The part of the screen at each of its edges where a drop that rearranges goes along the whole edge of the workspace:
    /// of the width of the screen at the left and the right, of the height at the top and the bottom
    static let edgeShare: CGFloat = 1.0 / 12

    /// The drop at `point`. A quick drag swaps the window with the window under the mouse. A drag that rearranges (the
    /// mouse was held still, see ``WindowDrag``) puts it next to the window under the mouse, on the side that the mouse is
    /// nearest to, or along the whole edge of the workspace near an edge of the screen.
    ///
    /// - Returns: nil over the tile of the dragged window itself, out of the workspaces, and on floating workspaces: the
    ///   window goes back to its tile
    @MainActor
    static func at(_ point: CGPoint, dragging window: Window, isRearranging: Bool) -> WindowDrop? {
        at(point, on: point.monitorApproximation.visibleWorkspace, dragging: window, isRearranging: isRearranging)
    }

    /// The drop at a point of the screen of the workspace, by the tiles of its last layout. It doesn't have to be shown, see
    /// ``Workspace/drop(of:at:)``
    @MainActor
    static func at(_ point: CGPoint, on workspace: Workspace, dragging window: Window, isRearranging: Bool) -> WindowDrop? {
        let visibleRect = workspace.workspaceMonitorInfo.visibleRect
        guard visibleRect.contains(point), !workspace.isFloatingLayout else { return nil }
        let root = workspace.rootTilingContainer
        guard root.allLeafWindowsRecursive.contains(where: { $0 != window && $0.lifeStatus.isInhabited }) else {
            return workspace == window.nodeWorkspace ? nil : .into(workspace)
        }
        if isRearranging, root.layout == .tiles, let edge = visibleRect.edge(near: point, share: edgeShare) {
            return along(edge, of: workspace, dragging: window)
        }
        // The virtual rects leave no gaps between the tiles: the target doesn't flicker on the way across a gap. The dragged
        // window keeps the virtual rect of its tile during the drag (the layout leaves it alone)
        guard let target = point.findWindowRecursively(in: root, virtual: true, fullscreenCoversAll: false),
              target != window,
              let tile = target.lastAppliedLayoutVirtualRect
        else { return isRearranging ? beyondTheColumns(point, of: root, dragging: window) : nil }
        return isRearranging ? .beside(target, tile.nearestEdge(to: point)) : .swap(target)
    }

    /// The empty part of a scrolling workspace whose columns don't fill the screen (``Config/columnsFillTheScreen``): a column beside the first or the last one
    /// - Returns: nil where a column is, and if the window is the only one of the column that it would go beside
    @MainActor
    private static func beyondTheColumns(_ point: CGPoint, of root: TilingContainer, dragging window: Window) -> WindowDrop? {
        guard root.layout == .scrolling, root.lastAppliedLayoutPhysicalRect?.contains(point) == true else { return nil }
        let columns = root.inhabitedChildren
        func position(_ point: CGPoint) -> CGFloat { root.orientation == .h ? point.x : point.y }
        let (column, side): (TreeNode?, CardinalDirection) = if let first = columns.first?.lastAppliedLayoutVirtualRect, position(point) < position(first.topLeftCorner) {
            (columns.first, root.orientation == .h ? .left : .up)
        } else if let last = columns.last?.lastAppliedLayoutVirtualRect, position(point) >= position(last.bottomRightCorner) {
            (columns.last, root.orientation == .h ? .right : .down)
        } else {
            (nil, .right)
        }
        // Another window of the column: the dragged one may leave a stack there
        return column?.allLeafWindowsRecursive.first { $0 != window && $0.lifeStatus.isInhabited }.map { .beside($0, side) }
    }

    @MainActor
    private static func along(_ edge: CardinalDirection, of workspace: Workspace, dragging window: Window) -> WindowDrop? {
        // A window that already lies along the whole edge stays where it is
        window.liesAlongTheWholeEdge(edge, of: workspace.rootTilingContainer) ? nil : .edge(workspace, edge)
    }

    /// The part of a window on a picture at each of its sides where a drop goes beside it, of its width or its height. The middle between them is
    /// as wide as both together
    private static let sideShare: CGFloat = 1.0 / 4

    /// The drop at a point of a picture of the workspace. The place says at once what is meant: the picture shows what comes out, and nobody has to
    /// know that a drag can be held still.
    /// - Near a side of a window it goes there.
    /// - In the middle of a window of the same workspace the two trade places. One that comes from another workspace has none to give: the two share
    ///   the place, side by side in its longer direction, the one that comes where the mouse is.
    /// - At an edge of the screen it goes along all of it, but only in the outer half of the side of the window that is there: a small picture had
    ///   no place beneath the last window of a column otherwise.
    /// - Returns: nil over its own place, also at an edge: it goes back. And where a drag on the screen has no drop either. And under a window in the
    ///   fullscreen of MarSpace: the picture shows that one alone, so no place among the tiles can be meant
    @MainActor
    static func at(_ point: CGPoint, onPictureOf workspace: Workspace, dragging window: Window) -> WindowDrop? {
        let (root, screen) = (workspace.rootTilingContainer, workspace.workspaceMonitorInfo.visibleRect)
        if root.windowThatFillsTheWorkspace != nil { return nil }
        guard !workspace.isFloatingLayout,
              let target = point.findWindowRecursively(in: root, virtual: true, fullscreenCoversAll: false),
              let tile = target.lastAppliedLayoutVirtualRect
        else { return at(point, on: workspace, dragging: window, isRearranging: true) } // Beside the tiles, or there are none
        if target == window { return nil }
        if root.layout == .tiles, let edge = screen.edge(near: point, share: edgeShare), tile.isNear(edge, point, share: sideShare / 2) {
            return along(edge, of: workspace, dragging: window)
        }
        if let side = tile.edge(near: point, share: sideShare) { return .beside(target, side) }
        return workspace == window.nodeWorkspace ? .swap(target) : .beside(target, tile.half(at: point))
    }

    var isSwap: Bool {
        if case .swap = self { true } else { false }
    }

    /// Ids and names only: no window titles in the log
    var logDescription: String {
        switch self {
            case .swap(let target): "swap with \(target.windowId.description)"
            case .beside(let target, let side): "beside \(target.windowId.description) \(side.rawValue)"
            case .edge(let workspace, let side): "along the \(side.rawValue) edge of \(workspace.name)"
            case .into(let workspace): "into \(workspace.name)"
        }
    }

    /// The workspace that the dragged window goes to
    @MainActor
    var workspace: Workspace? {
        switch self {
            case .swap(let target), .beside(let target, _): target.nodeWorkspace
            case .edge(let workspace, _), .into(let workspace): workspace
        }
    }

    /// The windows that the drop puts elsewhere: the dragged window, and the window that it trades places with
    func movedWindows(_ window: Window) -> [Window] {
        if case .swap(let target) = self { [window, target] } else { [window] }
    }

    /// The windows are still in the tiling trees: one may have been closed, or moved by a shortcut, during the drag
    @MainActor
    func canApply(to window: Window) -> Bool {
        guard window.lifeStatus.isInhabited, case .tilingContainer = window.windowParentCases else { return false }
        switch self {
            case .swap(let target), .beside(let target, _):
                guard target != window, target.lifeStatus.isInhabited, case .tilingContainer = target.windowParentCases else { return false }
                return true
            case .edge(let workspace, _), .into(let workspace):
                return workspace.isBound && !workspace.isFloatingLayout
        }
    }

    /// The window takes its new place, and the dialogs of the moved windows go along. The trees of both workspaces are normalized, as the refresh session does next
    @MainActor
    func apply(to window: Window) {
        let from = window.nodeWorkspace
        let to = workspace
        let moved = movedWindows(window).map { (window: $0, source: $0.nodeWorkspace) }
        switch self {
            case .swap(let target):
                swapWindows(mruDominant: window, target)
            case .beside(let target, let side):
                window.leaveTilingTree()
                window.bind(beside: target, side)
            case .edge(let workspace, let side):
                window.leaveTilingTree()
                let root = workspace.rootTilingContainer
                if root.orientation == side.orientation || root.layout != .tiles || root.inhabitedChildren.isEmpty {
                    window.bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: side.isPositive ? INDEX_BIND_LAST : 0)
                } else {
                    createImplicitContainerAndMoveWindow(window, workspace, side)
                }
            case .into(let workspace):
                window.leaveTilingTree()
                window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: 0)
        }
        for (window, source) in moved { window.takeAlong(from: source) }
        from?.normalizeContainers()
        if let to, to != from { to.normalizeContainers() }
    }

    /// Like ``apply(to:)``, for a window on a picture. One that is dragged on the screen has the focus since it was clicked. Nobody clicked this one:
    /// on its own workspace, what has the focus of the workspace keeps it. On another one it's the last used window from then on, as after the
    /// command that moves a window
    @MainActor
    func applyKeepingTheFocus(to window: Window) {
        let focused = window.nodeWorkspace?.mostRecentWindowRecursive
        apply(to: window)
        focused?.markAsMostRecentChild()
    }

    /// The places that the moved windows go to (see ``movedWindows(_:)``): the tiles that the layout gives them after the
    /// drop. The drop is tried and taken back (see `tryOut`): nothing changes, nothing is sent.
    ///
    /// - Returns: empty for a floating workspace, where the window would float
    @MainActor
    func tiles(of window: Window) -> [Rect] {
        guard let to = workspace, let from = window.nodeWorkspace, !to.isFloatingLayout else { return [] }
        let workspaces = to == from ? [to] : [to, from]
        let tiles = tryOut(workspaces) {
            apply(to: window)
            return workspaces.filter(\.isVisible).reduce(into: [Window: Rect]()) { tiles, workspace in
                tiles.merge(workspace.tilesOnTheScreen()) { _, new in new }
            }
        }
        return movedWindows(window).compactMap { tiles[$0] }
    }
}

extension Window {
    /// The window is the first (or the last) child of the root along §edge§: it takes the whole edge already
    @MainActor
    fileprivate func liesAlongTheWholeEdge(_ edge: CardinalDirection, of root: TilingContainer) -> Bool {
        let children = root.inhabitedChildren
        return parent === root && root.orientation == edge.orientation && (edge.isPositive ? children.last : children.first) === self
    }

    /// The window leaves its place in the tiling tree for another one: its dwindle split anchor takes its weight back, and
    /// the container that it leaves is normalized (e.g. flattened, if one child is left) before it's put elsewhere
    @MainActor
    fileprivate func leaveTilingTree() {
        returnWeightToDwindleSplitAnchor()
        let workspace = nodeWorkspace
        unbindFromParent()
        workspace?.normalizeContainers()
    }

    /// See ``WindowDrop/beside(_:_:)``
    @MainActor
    fileprivate func bind(beside target: Window, _ side: CardinalDirection) {
        guard let (parent, index) = target.nearestAliveTilingParent() else { return }
        if let root = target.nodeWorkspace?.rootTilingContainer,
           root.layout == .scrolling,
           side.orientation == root.orientation,
           let column = target.parentsWithSelf.first(where: { $0.parent === root }),
           let columnIndex = column.ownIndex(in: .all)
        {
            bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: columnIndex + side.insertionOffset)
            return
        }
        let node = parent.children[index] // The target, or a container that holds only it
        if parent.orientation == side.orientation {
            if parent.layout == .tiles {
                let half = node.getWeight(side.orientation) / 2
                node.setWeight(side.orientation, half)
                bind(to: parent, adaptiveWeight: half, index: index + side.insertionOffset)
                dwindleSplitAnchor = node // It takes its weight back when this window leaves
            } else {
                bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: index + side.insertionOffset)
            }
        } else {
            let binding = node.unbindFromParent()
            let container = TilingContainer(parent: parent, adaptiveWeight: binding.adaptiveWeight, side.orientation, .tiles, index: binding.index)
            node.bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: 0)
            bind(to: container, adaptiveWeight: WEIGHT_AUTO, index: side.insertionOffset)
        }
    }
}

extension Rect {
    /// How far `point` is from each edge, in parts of the width or the height
    private func relativeDistances(to point: CGPoint) -> [(edge: CardinalDirection, distance: CGFloat)] {
        guard width > 0, height > 0 else { return [] }
        return [
            (.left, (point.x - minX) / width),
            (.right, (maxX - point.x) / width),
            (.up, (point.y - minY) / height),
            (.down, (maxY - point.y) / height),
        ]
    }

    /// The edge that `point` is within `share` of the width or the height of. The nearest one in a corner
    fileprivate func edge(near point: CGPoint, share: CGFloat) -> CardinalDirection? {
        relativeDistances(to: point).filter { $0.distance < share }.min { $0.distance < $1.distance }?.edge
    }

    /// `point` is within `share` of the width or the height of this edge, whichever is the nearest one
    fileprivate func isNear(_ edge: CardinalDirection, _ point: CGPoint, share: CGFloat) -> Bool {
        relativeDistances(to: point).contains { $0.edge == edge && $0.distance < share }
    }

    /// Which of the halves `point` is in, if two share it
    fileprivate func half(at point: CGPoint) -> CardinalDirection {
        switch longerSide {
            case .h: point.x < center.x ? .left : .right
            case .v: point.y < center.y ? .up : .down
        }
    }

    /// The edge nearest to `point`, relative to the width and the height: the diagonals divide the rect into the parts of
    /// the four edges
    fileprivate func nearestEdge(to point: CGPoint) -> CardinalDirection {
        relativeDistances(to: point).min { $0.distance < $1.distance }?.edge ?? .right
    }
}
