import AppKit
import Common

open class TreeNode: Equatable, AeroAny {
    private var _children: [TreeNode] = []
    var children: [TreeNode] { _children }
    fileprivate final weak var _parent: NonLeafTreeNodeObject? = nil
    final var parent: NonLeafTreeNodeObject? { _parent }
    private var adaptiveWeight: CGFloat
    let _mruChildren: MruStack<TreeNode> = MruStack()
    // Usages:
    // - resize with mouse
    // - makeFloatingWindowsSeenAsTiling in focus command
    var lastAppliedLayoutVirtualRect: Rect? = nil  // as if inner gaps were always zero
    // Usages:
    // - resize with mouse
    // - drag window with mouse
    // - move-mouse command
    // - focus-follows-mouse
    var lastAppliedLayoutPhysicalRect: Rect? = nil // with real inner gaps
    final var unboundStacktrace: StackTrace? = nil
    /// Incremented every time the node is bound. Allows to detect that the node was moved after some point in time
    private(set) final var bindingGeneration: UInt64 = 0
    var isBound: Bool { parent != nil } // todo drop, once AeroSpace issue #1215 is fixed

    @MainActor
    init(parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.adaptiveWeight = adaptiveWeight
        bind(to: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    fileprivate init() {
        adaptiveWeight = 0
    }

    /// See: ``getWeight(_:)``
    func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        guard let parent else { die("Can't change weight if TreeNode doesn't have parent") }
        switch getChildParentRelation(child: self, parent: parent) {
            case .tiling(let parent):
                if parent.orientation != targetOrientation {
                    die("You can't change \(targetOrientation) weight of nodes located in \(parent.orientation) container")
                }
                if parent.layout == .accordion {
                    die("Weight can't be changed for nodes whose parent has 'accordion' layout")
                }
                adaptiveWeight = newValue
            default:
                die("Can't change weight")
        }
    }

    /// Weight itself doesn't make sense. The parent container controls semantics of weight
    @MainActor
    func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        guard let parent else { die("Weight doesn't make sense for containers without parent") }
        return switch getChildParentRelation(child: self, parent: parent) {
            case .tiling(let parent):
                parent.orientation == targetOrientation ? adaptiveWeight : parent.getWeight(targetOrientation)
            case .rootTilingContainer: parent.getWeight(targetOrientation)
            case .floatingWindow, .macosNativeFullscreenWindow: dieT("Weight doesn't make sense for floating windows")
            case .macosNativeMinimizedWindow: dieT("Weight doesn't make sense for minimized windows")
            case .macosPopupWindow: dieT("Weight doesn't make sense for popup windows")
            case .macosNativeHiddenAppWindow: dieT("Weight doesn't make sense for windows of hidden apps")
            case .shimContainerRelation: dieT("Weight doesn't make sense for stub containers")
        }
    }

    @MainActor
    @discardableResult
    func bind(to newParent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int, recency: BindingRecency = .most) -> BindingData? {
        if isDebug, let newParent = newParent as? TilingContainer, newParent.lifeStatus != .alive {
            die("Binding is possible only to alive TilingContainers")
        }

        let result = unbindIfBound()

        if newParent === NilTreeNode.instance {
            return result
        }
        let relation = getChildParentRelation(child: self, parent: newParent) // Side effect: verify relation
        if adaptiveWeight == WEIGHT_AUTO {
            switch relation {
                case .tiling(let newParent) where newParent.layout == .scrolling:
                    self.adaptiveWeight = 1 // A new column is as long as the column length (see Layout.scrolling)
                case .tiling(let newParent):
                    let newParentInhabitedChildren = newParent.inhabitedChildren
                    self.adaptiveWeight = CGFloat(newParentInhabitedChildren.sumOfDouble { $0.getWeight(newParent.orientation) }).div(newParentInhabitedChildren.count) ?? 1
                case .floatingWindow, .macosNativeFullscreenWindow,
                     .rootTilingContainer, .macosNativeMinimizedWindow,
                     .shimContainerRelation, .macosPopupWindow, .macosNativeHiddenAppWindow:
                    self.adaptiveWeight = WEIGHT_DOESNT_MATTER
            }
        } else {
            self.adaptiveWeight = adaptiveWeight
        }
        newParent._children.insert(self, at: index != INDEX_BIND_LAST ? index : newParent._children.count)
        _parent = newParent
        bindingGeneration &+= 1
        unboundStacktrace = nil
        // todo consider disabling automatic mru propogation
        // 1. "floating windows" in FocusCommand break the MRU because of that :(
        // 2. Misbehaved apps that abuse real window as popups AeroSpace issue #106 (the
        //    last appeared window, is not necessarily the one that has the focus)
        if recency == .least {
            newParent._mruChildren.pushAsLeastRecent(self)
        } else if newParent is Workspace, anyLeafWindowRecursive == nil {
            // The containers of a workspace are created by the first one who reads them (``Workspace/floatingWindowsContainer``
            // and the others): nobody used them yet. As the most recent one, such a container took the focus of the workspace
            // from the window that had it last
            newParent._mruChildren.pushAsLeastRecent(self)
        } else {
            markAsMostRecentChild()
        }
        return result
    }

    private func unbindIfBound() -> BindingData? {
        guard let _parent else { return nil }

        let index = _parent._children.remove(element: self) ?? dieT("Can't find child in its parent")
        check(_parent._mruChildren.remove(self))
        self._parent = nil
        unboundStacktrace = .now

        return BindingData(parent: _parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    func markAsMostRecentChild() {
        guard let _parent else { return }
        _parent._mruChildren.pushOrRaise(self)
        _parent.markAsMostRecentChild()
    }

    var mostRecentChild: TreeNode? { _mruChildren.mostRecent ?? children.last }

    /// The window that was used last. A child without windows says nothing: e.g. the container of the floating windows, whose last one was just closed
    var mostRecentWindowRecursive: Window? { self as? Window ?? _mruChildren.lazy.compactMap(\.mostRecentWindowRecursive).first }

    /// The windows of the node, the most recently used one first: the order in which they cover each other, as far as
    /// MarSpace knows it (the window server isn't asked)
    @MainActor
    var windowsMostRecentFirst: [Window] {
        if let window = self as? Window { return [window] }
        let recent = Array(_mruChildren)
        return (recent + children.filter { !recent.contains($0) }).flatMap(\.windowsMostRecentFirst)
    }

    var mostRecentInhabitedChild: TreeNode? {
        _mruChildren.first { $0.tilingTreeNodeCasesOrDie().isInhabited } ?? inhabitedChildren.last
    }

    var inhabitedChildren: [TreeNode] {
        children.filter { $0.tilingTreeNodeCasesOrDie().isInhabited }
    }

    @discardableResult
    func unbindFromParent() -> BindingData {
        unbindIfBound() ?? dieT("\(self) is already unbound. The stacktrace where it was unbound:\n\(unboundStacktrace.map(\.description) ?? "unknown")")
    }

    nonisolated public static func == (lhs: TreeNode, rhs: TreeNode) -> Bool {
        lhs === rhs
    }

    private var userData: [String: Any] = [:]
    func getUserData<T>(key: TreeNodeUserDataKey<T>) -> T? { userData[key.key] as! T? }
    func putUserData<T>(key: TreeNodeUserDataKey<T>, data: T) {
        userData[key.key] = data
    }
    @discardableResult
    func cleanUserData<T>(key: TreeNodeUserDataKey<T>) -> T? { userData.removeValue(forKey: key.key) as! T? }
}

// MARK: Nodes that only change their place

// ``TreeNode/bind(to:adaptiveWeight:index:recency:)`` alone counts as a use of the node and of all that it's in: a node that MarSpace puts elsewhere by itself
// would become the last one used

extension TreeNode {
    /// `node`, which is in no tree, comes to the place of this one, with its weight and its place in the order of use. This one is in no tree then
    @MainActor
    func replace(with node: TreeNode) {
        guard let parent else { die("Only a node in a tree has a place") }
        let orderOfUse = parent._mruChildren.map { $0 === self ? node : $0 }
        let binding = unbindFromParent()
        node.bind(to: parent, adaptiveWeight: binding.adaptiveWeight, index: binding.index, recency: .least)
        parent._mruChildren.replaceAll(with: orderOfUse)
    }
}

extension TilingContainer {
    /// The children of `other` go to the end of this container, with their weights
    @MainActor
    func takeChildren(of other: TilingContainer) {
        take(other.children, orderOfUse: Array(other._mruChildren))
    }

    /// The windows of `other` and of the containers in it go to the end of this container, which can be `other` itself. They are all equally large
    @MainActor
    func takeWindows(of other: TilingContainer) {
        take(other.allLeafWindowsRecursive, orderOfUse: other.windowsMostRecentFirst, adaptiveWeight: 1)
    }

    /// In the order of `nodes`. Among the children that were used, they come after those that are there
    /// - Parameters:
    ///   - orderOfUse: `nodes`, the last used one first
    ///   - adaptiveWeight: nil: each one keeps its own
    @MainActor
    private func take(_ nodes: [TreeNode], orderOfUse: [TreeNode], adaptiveWeight: CGFloat? = nil) {
        for node in nodes {
            let binding = node.unbindFromParent()
            node.bind(to: self, adaptiveWeight: adaptiveWeight ?? binding.adaptiveWeight, index: INDEX_BIND_LAST, recency: .least)
        }
        let taken = Set(nodes.map(ObjectIdentifier.init))
        _mruChildren.replaceAll(with: _mruChildren.filter { !taken.contains(ObjectIdentifier($0)) } + orderOfUse)
    }
}

/// The order in which the windows of the workspaces were used, for a change that binds many of them again, to nodes that weren't there before
/// (``TilingContainer/takeChildren(of:)`` and the others keep it from one node to another by themselves).
///
/// The tree has no order between the windows of two containers, only between the containers: each one was used when its last window was. So a nested tree can't
/// have every order that a flat one has
@MainActor
struct OrderOfUse {
    /// By window, in its workspace: 0 is the last one used
    private let positions: [OpaqueWindowId: Int]

    /// As it is now
    init() {
        positions = Workspace.all.reduce(into: [:]) { result, workspace in
            for (position, window) in workspace.windowsMostRecentFirst.enumerated() { result[window.windowId] = position }
        }
    }

    /// The windows have it again, wherever they are now. The ones that weren't in a workspace come last
    func restore(in workspaces: [Workspace] = Workspace.all) {
        for workspace in workspaces { workspace.orderChildrenByUse(positions) }
    }
}

extension TreeNode {
    /// - Returns: the position of its window that was used last
    @MainActor
    @discardableResult
    fileprivate func orderChildrenByUse(_ positions: [OpaqueWindowId: Int]) -> Int {
        if let window = self as? Window { return positions[window.windowId] ?? .max }
        let children = _mruChildren.map { (node: $0, position: $0.orderChildrenByUse(positions)) }.sorted { $0.position < $1.position } // Stable
        _mruChildren.replaceAll(with: children.map(\.node))
        return children.first?.position ?? .max
    }
}

// MARK: A change of the tree that is tried and taken back (see `tryOut`)

extension TreeNode {
    /// What a change of the tree can change of the node: where it's bound, its weight, its children and the order of the
    /// most recent ones, and the rects that a layout recorded
    struct TreeState {
        fileprivate let children: [TreeNode]
        fileprivate let parent: NonLeafTreeNodeObject?
        fileprivate let adaptiveWeight: CGFloat
        fileprivate let mostRecentChildren: [TreeNode]
        fileprivate let bindingGeneration: UInt64
        fileprivate let unboundStacktrace: StackTrace?
        fileprivate let lastAppliedLayoutPhysicalRect: Rect?
        fileprivate let lastAppliedLayoutVirtualRect: Rect?
    }

    @MainActor
    var treeState: TreeState {
        TreeState(
            children: _children,
            parent: _parent,
            adaptiveWeight: adaptiveWeight,
            mostRecentChildren: Array(_mruChildren),
            bindingGeneration: bindingGeneration,
            unboundStacktrace: unboundStacktrace,
            lastAppliedLayoutPhysicalRect: lastAppliedLayoutPhysicalRect,
            lastAppliedLayoutVirtualRect: lastAppliedLayoutVirtualRect,
        )
    }

    /// Exactly as it was: not by binding (which counts the binding generation and makes the node the most recent child)
    @MainActor
    func restore(_ state: TreeState) {
        _children = state.children
        _parent = state.parent
        adaptiveWeight = state.adaptiveWeight
        _mruChildren.replaceAll(with: state.mostRecentChildren)
        bindingGeneration = state.bindingGeneration
        unboundStacktrace = state.unboundStacktrace
        lastAppliedLayoutPhysicalRect = state.lastAppliedLayoutPhysicalRect
        lastAppliedLayoutVirtualRect = state.lastAppliedLayoutVirtualRect
    }
}

// periphery:ignore - Generic T is used
struct TreeNodeUserDataKey<T> {
    let key: String
}

let WEIGHT_DOESNT_MATTER = CGFloat(-2)
/// Splits containers evenly if tiling.
///
/// Reset weight is bind to workspace (aka "floating windows")
let WEIGHT_AUTO = CGFloat(-1)

let INDEX_BIND_LAST = -1

/// Where a node that is bound comes among the children that were used recently. A node that keeps its place among them: ``TreeNode/replace(with:)`` and
/// ``TilingContainer/takeChildren(of:)``
enum BindingRecency {
    /// It's used now
    case most
    /// It only changes its place: after all that are there
    case least
}

struct BindingData {
    let parent: NonLeafTreeNodeObject
    let adaptiveWeight: CGFloat
    let index: Int
}

final class NilTreeNode: TreeNode, NonLeafTreeNodeObject {
    override private init() {
        super.init()
    }
    @MainActor static let instance = NilTreeNode()
}
