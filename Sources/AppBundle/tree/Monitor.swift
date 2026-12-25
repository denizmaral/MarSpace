import AppKit
import Common

@MainActor private var positionToMonitor: [MonitorPosition: Monitor] = [:]

final class Monitor: TreeNode, NonLeafTreeNodeObject {
    fileprivate var _info: MonitorInfo
    var info: MonitorInfo { _info }

    @MainActor fileprivate init(_ info: MonitorInfo) {
        self._info = info
        super.init(parent: NilTreeNode.instance, adaptiveWeight: 0, index: 0)
    }

    override func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        info.visibleRectPaddedByOuterGaps.getDimension(targetOrientation)
    }

    override func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        die("It's not possible to change weight of Monitor")
    }

    @MainActor static var all: [Monitor] { Array(positionToMonitor.values) }
}

@MainActor private func rearrangeMonitors(_ infos: [MonitorInfo] = globalUnsortedMonitorInfos) {
    var newInfos = infos.grouped(by: \.position).mapValues { $0.singleOrNil().orDie() }

    var oldPositionToMonitor = positionToMonitor
    positionToMonitor = [:]

    var newToClosestOld = [MonitorPosition: MonitorPosition]()
    var oldToClosestNew = [MonitorPosition: MonitorPosition]()

    for position in newInfos.keys {
        newToClosestOld[position] = oldPositionToMonitor.keys.minBy { $0.distance(to: position) }
    }

    for position in oldPositionToMonitor.keys {
        oldToClosestNew[position] = newInfos.keys.minBy { $0.distance(to: position) }
    }

    for (newPosition, closestOldPosition) in newToClosestOld {
        if oldToClosestNew[closestOldPosition] == newPosition { // The closest of each other
            positionToMonitor[newPosition] = oldPositionToMonitor.removeValue(forKey: closestOldPosition)
            positionToMonitor[newPosition].orDie()._info = newInfos.removeValue(forKey: newPosition).orDie()
        }
    }

    var monitors = oldPositionToMonitor.values.sortedBy { $0.info.position.distance(to: .ofMainMonitor) } // [Monitor]
    let monitorInfos = newInfos.values.sortedBy { $0.position.distance(to: .ofMainMonitor) } // [MonitorInfo]

    let mainMonitor = positionToMonitor[.ofMainMonitor] ?? positionToMonitor.first?.value
    while monitors.count > monitorInfos.count, let mainMonitor {
        let monitor = monitors.removeLast()
        for child in monitor.children {
            switch child.nodeCases {
                case .floatingWindowsContainer,
                     .macosFullscreenWindowsContainer,
                     .macosHiddenAppsWindowsContainer,
                     .macosMinimizedWindowsContainer,
                     .macosPopupWindowsContainer,
                     .monitor,
                     .tilingContainer,
                     .window,
                     .workspace: illegalChildParentRelation(child: child, parent: monitor)
                case .workspacesContainer(let it):
                    for workspace in it.children {
                        workspace.bind(to: mainMonitor.getWorkspacesContainerOrCreate(), adaptiveWeight: 1, index: INDEX_BIND_LAST)
                    }
            }
        }
    }

    for j in monitors.indices {
        monitors[j]._info = monitorInfos.getOrNil(atIndex: j).orDie()
        positionToMonitor[monitors[j].info.position] = monitors[j]
    }

    var i = monitors.count
    while let monitorInfo = monitorInfos.getOrNil(atIndex: i) {
        let monitor = Monitor(monitorInfo)
        monitors.append(monitor)
        positionToMonitor[monitor.info.position] = monitor
        i += 1
    }
}

extension MonitorInfo {
    @MainActor var visibleWorkspace: Workspace { // todo revisit this API
        let monitor = toMonitorOrRearrangeMonitors()
        return monitor.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate(parent: monitor)
    }

    @MainActor func toMonitorOrRearrangeMonitors() -> Monitor {
        if let existing = positionToMonitor[position] {
            return existing
        }
        rearrangeMonitors() // If monitor configuration changed
        // Normally, recursion should happen only once more because we must take the value from the cache
        // (Unless, monitor configuration data race happens)
        return self.toMonitorOrRearrangeMonitors()
    }

    @MainActor func setVisibleWorkspace(_ workspace: Workspace) -> Bool { // todo revisit this API (new name: setVisibleWorkspace)
        let container = toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        return container.setVisibleWorkspace(workspace)
    }

    /// The workspace comes from the monitor that it's on, which shows another one if it showed this one. If the one whose place it takes had the
    /// focus, it gets it: nobody sees the other one anymore
    /// - Returns: false if the settings assign the workspace to another monitor: nothing changes
    @MainActor func takeWorkspace(_ workspace: Workspace) -> Bool {
        let source = workspace.isVisible ? workspace.workspaceMonitorInfo : nil
        let focused = globalFocus.workspace
        let takesThePlaceOfTheFocus = focused != workspace && focused.isVisible && focused.workspaceMonitorInfo.position == position
        guard setVisibleWorkspace(workspace) else { return false }
        if let source, source.position != position {
            let stubWorkspace = getStubWorkspace(for: source)
            check(
                source.setVisibleWorkspace(stubWorkspace),
                "getStubWorkspace generated incompatible stub workspace (\(stubWorkspace)) for the monitor (\(source))",
            )
        }
        return !takesThePlaceOfTheFocus || workspace.focusWorkspace()
    }

    @MainActor func bindWorkspace(_ workspace: Workspace) -> Bool {
        return toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate().bindWorkspace(workspace)
    }
}

/// The monitors follow the screens: one was added or removed, changed its resolution or its Dock, or took the place of
/// another one. The external display is unplugged and the built-in one opened: both are the only screen, at (0, 0), and
/// only their sizes and names tell them apart. The Dock and the menu bar settle after the screen: the visible rect of
/// the first notification may not be the last one
@MainActor func gcMonitors(_ infos: [MonitorInfo] = globalUnsortedMonitorInfos) {
    if infos.isEmpty { return } // Between two configurations of the displays
    let isUpToDate = infos.count == positionToMonitor.count && infos.allSatisfy { info in
        positionToMonitor[info.position]?.info.isSameScreen(as: info) == true
    }
    if !isUpToDate { rearrangeMonitors(infos) }
}

extension MonitorInfo {
    fileprivate func isSameScreen(as other: MonitorInfo) -> Bool {
        rect == other.rect && visibleRect == other.visibleRect && name == other.name && isMain == other.isMain &&
            monitorAppKitNsScreenScreensId == other.monitorAppKitNsScreenScreensId
    }
}
