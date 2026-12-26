import AppKit
import Common

struct FocusCommand: Command {
    let args: FocusCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        if let window = target.windowOrNil, await shouldFailBecauseFullscreen_nonCancellable(
            window: window,
            failIfFullscreen: args.failIfFullscreen,
            failIfMacosNativeFullscreen: args.failIfMacosNativeFullscreen,
        ) {
            return .fail
        }
        // The command goes by the order of use, and the floating windows are tiles only for it
        let orderOfUse = OrderOfUse()
        let floatingWindows = args.floatingAsTiling ? await makeFloatingWindowsSeenAsTiling(workspace: target.workspace, orderOfUse) : []
        defer {
            if args.floatingAsTiling {
                restoreFloatingWindows(floatingWindows: floatingWindows, workspace: target.workspace, orderOfUse)
            }
        }

        switch args.target {
            case .direction(let direction):
                let window = target.windowOrNil
                if let (parent, _, neighborIndex) = window?.closestParent(hasInhabitedChildrenInDirection: direction, withLayout: nil) {
                    guard let windowToFocus = parent.children[neighborIndex]
                        .findInhabitedLeafWindowRecursive(snappedTo: direction.opposite) else { return .fail(io.err(bugPrompt())) }
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return hitWorkspaceBoundaries(target, io, args, direction)
                }
            case .windowId(let windowId):
                if let windowToFocus = Window.get(byId: windowId) {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with ID \(windowId)"))
                }
            case .dfsIndex(let dfsIndex):
                if let windowToFocus = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive.getOrNil(atIndex: Int(dfsIndex)) {
                    return .from(bool: windowToFocus.focusWindow())
                } else {
                    return .fail(io.err("Can't find window with DFS index \(dfsIndex)"))
                }
            case .dfsRelative(let nextPrev):
                let windows = target.workspace.rootTilingContainer.allInhabitedLeafWindowsRecursive
                guard let currentIndex = windows.firstIndex(where: { $0 == target.windowOrNil }) else {
                    return .fail
                }
                var targetIndex = switch nextPrev {
                    case .dfsNext: currentIndex + 1
                    case .dfsPrev: currentIndex - 1
                }
                if !(0 ..< windows.count).contains(targetIndex) {
                    switch args.boundariesAction {
                        case .stop: return .succ
                        case .fail: return .fail
                        case .wrapAroundTheWorkspace: targetIndex = (targetIndex + windows.count) % windows.count
                        case .wrapAroundAllMonitors: return .fail(io.err(bugPrompt("Must be discarded by args parser")))
                    }
                }
                return .from(bool: windows[targetIndex].focusWindow())
        }
    }
}

@MainActor private func hitWorkspaceBoundaries(
    _ target: LiveFocus,
    _ io: CmdIo,
    _ args: FocusCmdArgs,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    if args.boundaries == .allMonitorsOuterFrame {
        guard let (monitors, index) = target.workspace.workspaceMonitorInfo.findRelativeMonitor(inDirection: direction) else {
            return .fail(io.err(bugPrompt("Should never happen. Can't find the current monitor")))
        }
        let wrapsAround = args.boundariesAction == .wrapAroundAllMonitors
        if let monitor = wrapsAround ? monitors.get(wrappingIndex: index) : monitors.getOrNil(atIndex: index) {
            return focus(monitor, from: target.workspace, direction)
        }
    }
    switch args.boundariesAction {
        case .stop:
            return .succ
        case .fail:
            return .fail
        case .wrapAroundTheWorkspace:
            return wrapAroundTheWorkspace(target, io, direction)
        case .wrapAroundAllMonitors:
            return .fail(io.err(bugPrompt("Must be discarded by args parser")))
    }
}

/// A step in this direction comes to the monitor: the next one, or the first one after the last one, which may be the same
@MainActor private func focus(_ monitor: MonitorInfo, from source: Workspace, _ direction: CardinalDirection) -> BinaryExitCode {
    let workspace = monitor.visibleWorkspace
    let window = workspace == source ? source.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite) : workspace.windowToEnter(direction)
    return .from(bool: window?.focusWindow() ?? workspace.focusWorkspace())
}

extension Workspace {
    /// The window that a step in this direction comes to from another monitor: the nearest tile. nil: the last used window. So where the tiles
    /// aren't all in sight (one of them fills the workspace, or the columns go on beside the screen), and where there are none
    @MainActor
    fileprivate func windowToEnter(_ direction: CardinalDirection) -> Window? {
        let isOneInSight = rootTilingContainer.windowThatFillsTheWorkspace != nil || mostRecentWindowRecursive?.isOnTheSpaceOfMacosFullscreen == true
        if isOneInSight || rootTilingContainer.layout == .scrolling { return nil }
        return findInhabitedLeafWindowRecursive(snappedTo: direction.opposite)
    }
}

@MainActor private func wrapAroundTheWorkspace(_ target: LiveFocus, _ io: CmdIo, _ direction: CardinalDirection) -> BinaryExitCode {
    guard let windowToFocus = target.workspace.findInhabitedLeafWindowRecursive(snappedTo: direction.opposite) else {
        return .fail(io.err(noWindowIsFocused))
    }
    return .from(bool: windowToFocus.focusWindow())
}

@MainActor private func makeFloatingWindowsSeenAsTiling(workspace: Workspace, _ orderOfUse: OrderOfUse) async -> [FloatingWindowData] {
    defer { orderOfUse.restore(in: [workspace]) }
    var _floatingWindows: [FloatingWindowData] = []
    for window in workspace.floatingWindows {
        // The observed frame includes a frame that was sent but not applied yet
        guard let center = await window.screenCenter() else { continue }

        let tilingParent: TilingContainer
        let index: Int
        if let target = center.coerce(in: workspace.workspaceMonitorInfo.visibleRectPaddedByOuterGaps)?
            .findWindowRecursively(in: workspace.rootTilingContainer, virtual: true, fullscreenCoversAll: false)
        {
            guard let targetCenter = await target.screenCenter() else { continue }
            guard let _tilingParent = target.parent as? TilingContainer else { continue }
            tilingParent = _tilingParent
            index = switch tilingParent.layout {
                case .tiles, .scrolling:
                    center.getProjection(tilingParent.orientation) >= targetCenter.getProjection(tilingParent.orientation)
                        ? target.ownIndex(in: .all).orDie() + 1
                        : target.ownIndex(in: .all).orDie()
                case .accordion:
                    center.getProjection(tilingParent.orientation) >= targetCenter.getProjection(tilingParent.orientation)
                        ? tilingParent.children.count
                        : 0
            }
        } else {
            index = 0
            tilingParent = workspace.rootTilingContainer
        }

        let data = window.unbindFromParent()
        let floatingWindowData = FloatingWindowData(
            window: window,
            center: center,
            tilingParent: tilingParent,
            adaptiveWeight: data.adaptiveWeight,
            index: index,
            ownState: window.floatingOwnState,
            tilingSlot: window.tilingSlot,
        )
        _floatingWindows.append(floatingWindowData)
    }
    let floatingWindows: [FloatingWindowData] = _floatingWindows.sortedBy { $0.center.getProjection($0.tilingParent.orientation) }.reversed()

    for floating in floatingWindows { // Make floating windows be seen as tiling
        floating.window.bind(to: floating.tilingParent, adaptiveWeight: 1, index: floating.index)
    }
    return floatingWindows
}

@MainActor private func restoreFloatingWindows(floatingWindows: [FloatingWindowData], workspace: Workspace, _ orderOfUse: OrderOfUse) {
    let lastUsed = workspace.mostRecentWindowRecursive // The command may have focused it
    defer {
        orderOfUse.restore(in: [workspace])
        lastUsed?.markAsMostRecentChild()
    }
    for floating in floatingWindows {
        floating.window.bind(to: workspace.floatingWindowsContainer, adaptiveWeight: floating.adaptiveWeight, index: INDEX_BIND_LAST)
        // It was a tile only for the command: binding it as one ended its pin and forgot its place in the tree
        floating.window.floatingOwnState = floating.ownState
        floating.window.tilingSlot = floating.tilingSlot
    }
}

private struct FloatingWindowData {
    let window: Window
    let center: CGPoint

    let tilingParent: TilingContainer
    let adaptiveWeight: CGFloat
    let index: Int

    /// See ``Window/bind(to:adaptiveWeight:index:)``
    let ownState: FloatingOwnState
    let tilingSlot: TilingSlot?
}

extension TreeNode {
    @MainActor func findInhabitedLeafWindowRecursive(snappedTo direction: CardinalDirection) -> Window? {
        switch nodeCases {
            case .workspace(let workspace):
                return workspace.rootTilingContainer.findInhabitedLeafWindowRecursive(snappedTo: direction)
            case .window(let window):
                return window.lifeStatus.isInhabited ? window : nil
            case .tilingContainer(let container):
                if direction.orientation == container.orientation {
                    return (direction.isPositive ? container.inhabitedChildren.last : container.inhabitedChildren.first)?
                        .findInhabitedLeafWindowRecursive(snappedTo: direction)
                } else {
                    return container.mostRecentInhabitedChild?.findInhabitedLeafWindowRecursive(snappedTo: direction)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer,
                 .monitor, .workspacesContainer,
                 .floatingWindowsContainer:
                die("Impossible")
        }
    }
}

extension Window {
    /// The center of what the user sees (``observedFrame``). An accessibility read until the frame is known
    @MainActor
    fileprivate func screenCenter() async -> CGPoint? {
        if let observedFrame { return observedFrame.center }
        return try? await getCenter(.nonCancellable)
    }
}
