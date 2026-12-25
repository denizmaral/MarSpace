import AppKit
import Common

struct MoveCommand: Command {
    let args: MoveCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        let direction = args.direction.val
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let currentWindow = target.windowOrNil else {
            return .fail(io.err(noWindowIsFocused))
        }
        if await shouldFailBecauseFullscreen_nonCancellable(
            window: currentWindow,
            failIfFullscreen: args.failIfFullscreen,
            failIfMacosNativeFullscreen: args.failIfMacosNativeFullscreen,
        ) {
            return .fail
        }
        // The window that went elsewhere flashes, the mouse pointer on it goes along
        let bindingGeneration = currentWindow.bindingGeneration
        let pointer = PointerOnWindow(currentWindow)
        defer {
            if currentWindow.bindingGeneration != bindingGeneration {
                MoveFlash.shared.flashAfterLayout([currentWindow])
                pointer?.followAfterLayout()
            }
        }
        switch currentWindow.windowParentCases {
            case nil: return .fail
            case .tilingContainer(let parent):
                if currentWindow.closestParent(hasInhabitedChildrenInDirection: direction, withLayout: nil) == nil {
                    switch monitorBeyondTheEdge(of: currentWindow, direction, args) {
                        case .failure(let message): return .fail(io.err(message))
                        case .success(let monitor?): return moveOn(currentWindow, to: monitor, direction, io)
                        case .success(nil): break
                    }
                }
                guard let indexOfCurrent = currentWindow.ownIndex(in: .all) else { return .fail(io.err(bugPrompt())) }
                if parent.orientation == direction.orientation,
                   let siblingIndex = parent.inhabitedSiblingIndex(of: indexOfCurrent, in: direction)
                {
                    switch parent.children[siblingIndex].tilingTreeNodeCasesOrDie().resolvedThroughMustBeFlattenedRecursive() {
                        case .tilingContainer(let topLevelSiblingTargetContainer):
                            return deepMoveIn(window: currentWindow, into: topLevelSiblingTargetContainer, moveDirection: direction, io)
                        case .window: // "swap windows"
                            let prevBinding = currentWindow.unbindFromParent()
                            currentWindow.bind(to: parent, adaptiveWeight: prevBinding.adaptiveWeight, index: siblingIndex)
                            return .succ
                    }
                } else {
                    return moveOut(tilingWindow: currentWindow, direction: direction, io, args)
                }
            case .floatingWindowsContainer:
                return moveFloating(currentWindow, direction, pointer, io, args)
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer:
                return .fail(io.err(moveOutMacosUnconventionalWindow))
            case .macosPopupWindowsContainer:
                return .fail(io.err(bugPrompt())) // Impossible
        }
    }
}

/// The monitor in that direction. nil: there is none, or the boundaries don't let the window go on to it
@MainActor private func monitorBeyondTheEdge(of window: Window, _ direction: CardinalDirection, _ args: MoveCmdArgs) -> Result<MonitorInfo?, String> {
    guard args.boundaries == .allMonitorsOuterFrame else { return .success(nil) }
    guard let (monitors, index) = window.nodeMonitorInfo?.findRelativeMonitor(inDirection: direction) else {
        return .failure("Should never happen. Can't find the current monitor")
    }
    return .success(monitors.getOrNil(atIndex: index))
}

/// A step further, not a new home: no rule of its app comes from it, unlike from a move to a workspace or a monitor (`assignAppWorkspace`)
@MainActor private func moveOn(_ window: Window, to monitor: MonitorInfo, _ direction: CardinalDirection, _ io: CmdIo) -> BinaryExitCode {
    moveWindow(window, to: monitor, direction, io, focusFollowsWindow: globalFocus.windowOrNil == window, failIfNoop: false)
}

/// A floating window has no neighbors to trade places with: it goes on in steps, the last one to the edge of the screen. From the edge it goes on to
/// the next monitor and comes in at the side that it comes from, like a tile
/// - Parameter pointer: it goes along with a step too, which doesn't bind the window anew
@MainActor private func moveFloating(
    _ window: Window, _ direction: CardinalDirection, _ pointer: PointerOnWindow?, _ io: CmdIo, _ args: MoveCmdArgs,
) -> BinaryExitCode {
    guard let frame = window.floatingFrameWhenShown, let screen = window.nodeMonitorInfo?.visibleRect else {
        return .fail(io.err(unknownFrame(window)))
    }
    let room = frame.room(direction, in: screen)
    if room >= 1 { // A part of a point is the rounding of its app
        window.floatingFrameToApply = FloatingFrame(frame.moved(direction, by: min(CGFloat(Action.step), room)), on: screen)
        pointer?.followAfterLayout()
        return .succ
    }
    switch monitorBeyondTheEdge(of: window, direction, args) {
        case .failure(let message): return .fail(io.err(message))
        case .success(nil):
            return switch args.boundariesAction {
                case .fail: .fail
                case .stop, .createImplicitContainer: .succ // It's in no container
            }
        case .success(let monitor?):
            let result = moveOn(window, to: monitor, direction, io)
            if window.nodeWorkspace === monitor.visibleWorkspace { // Not a dialog that a window rule leaves with its window
                let there = frame.moved(from: screen, to: monitor.visibleRect)
                let atTheSide = there.moved(direction.opposite, by: there.room(direction.opposite, in: monitor.visibleRect))
                window.floatingFrameToApply = FloatingFrame(atTheSide, on: monitor.visibleRect)
            }
            return result
    }
}

func unknownFrame(_ window: Window) -> String { "MarSpace doesn't know yet where window \(window.windowId) is" }

@MainActor private func hitWorkspaceBoundaries(
    _ window: Window,
    _ workspace: Workspace,
    _ args: MoveCmdArgs,
    _ direction: CardinalDirection,
) -> BinaryExitCode {
    switch args.boundariesAction {
        case .stop: return .succ
        case .fail: return .fail
        case .createImplicitContainer:
            // The columns of a scrolling workspace stay its root container
            if workspace.rootTilingContainer.layout == .scrolling { return .succ }
            createImplicitContainerAndMoveWindow(window, workspace, direction)
            return .succ
    }
}

private let moveOutMacosUnconventionalWindow = "moving macOS fullscreen, minimized windows and windows of hidden apps isn't yet supported. This behavior is subject to change"

@MainActor private func moveOut(
    tilingWindow window: Window,
    direction: CardinalDirection,
    _ io: CmdIo,
    _ args: MoveCmdArgs,
) -> BinaryExitCode {
    let proposedSibling = window.parents.first(where: { proposedSibling in
        return switch proposedSibling.parent?.cases {
            case .tilingContainer(let proposedParent):
                switch proposedParent.lifeStatus {
                    case .alive: proposedParent.orientation == direction.orientation
                    case .mustBeFlattened, .deadOrInvisible: false
                }
            // Stop searching: we have hit the workspace
            case nil, .workspace: true
            // Impossible: tilingContainer's parent can only be a workspace or tilingContainer
            case .floatingWindowsContainer,
                 .macosMinimizedWindowsContainer,
                 .monitor,
                 .workspacesContainer,
                 .macosFullscreenWindowsContainer,
                 .macosHiddenAppsWindowsContainer,
                 .macosPopupWindowsContainer: true
        }
    }) as? TilingContainer
    guard let proposedSibling else { return .fail(io.err(bugPrompt())) } // Impossible
    switch proposedSibling.tilingContainerParentCases {
        case .unbound: return .fail
        case .tilingContainer(let parent):
            check(parent.orientation == direction.orientation)
            guard let ownIndex = proposedSibling.ownIndex(in: .all) else { return .fail(io.err(bugPrompt())) }
            window.returnWeightToDwindleSplitAnchor() // It leaves its container
            window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: ownIndex + direction.insertionOffset)
            return .succ
        case .workspace(let parent):
            return hitWorkspaceBoundaries(window, parent, args, direction)
    }
}

@MainActor func createImplicitContainerAndMoveWindow(
    _ window: Window,
    _ workspace: Workspace,
    _ direction: CardinalDirection,
) {
    window.returnWeightToDwindleSplitAnchor() // It leaves its container
    let prevRoot = workspace.rootTilingContainer
    prevRoot.unbindFromParent()
    // Force tiles layout
    _ = TilingContainer(parent: workspace, adaptiveWeight: WEIGHT_AUTO, direction.orientation, .tiles, index: 0)
    check(prevRoot != workspace.rootTilingContainer)
    prevRoot.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: 0)
    window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: direction.insertionOffset)
}

@MainActor private func deepMoveIn(window: Window, into container: TilingContainer, moveDirection: CardinalDirection, _ io: CmdIo) -> BinaryExitCode {
    let deepTarget = container.tilingTreeNodeCasesOrDie().findDeepMoveInTargetRecursive(moveDirection.orientation)
    window.returnWeightToDwindleSplitAnchor() // It leaves its container
    switch deepTarget {
        case .tilingContainer(let deepTarget):
            window.bind(to: deepTarget, adaptiveWeight: WEIGHT_AUTO, index: 0)
        case .window(let deepTarget):
            guard let (parent, deepTargetIndex) = deepTarget.nearestAliveTilingParent() else { return .fail(io.err(bugPrompt())) }
            window.bind(to: parent, adaptiveWeight: WEIGHT_AUTO, index: deepTargetIndex + 1)
    }
    return .succ
}

extension TilingTreeNodeCases {
    @MainActor fileprivate func findDeepMoveInTargetRecursive(_ orientation: Orientation) -> TilingTreeNodeCases {
        switch self {
            case .window:
                self
            case .tilingContainer(let container):
                switch container.lifeStatus {
                    case .alive where container.orientation == orientation:
                        .tilingContainer(container)
                    case .alive, .mustBeFlattened:
                        container.mostRecentInhabitedChild.orDie("Inhabited containers must have at least one inhabited child")
                            .tilingTreeNodeCasesOrDie()
                            .findDeepMoveInTargetRecursive(orientation)
                    case .deadOrInvisible:
                        die("Tombstone containers are skipped by the callers")
                }
        }
    }
}

func shouldFailBecauseFullscreen_nonCancellable(
    window: Window,
    failIfFullscreen: Bool,
    failIfMacosNativeFullscreen: Bool,
) async -> Bool {
    if failIfFullscreen && window.isFullscreen {
        return true
    }
    if failIfMacosNativeFullscreen {
        if true == (try? await window.isMacosFullscreen(.nonCancellable)) {
            return true
        }
    }
    return false
}
