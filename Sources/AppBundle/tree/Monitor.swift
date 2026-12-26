import AppKit
import Common

final class Monitor: TreeNode, NonLeafTreeNodeObject {
    let display: DisplayId
    fileprivate var _info: MonitorInfo
    var info: MonitorInfo { _info }

    @MainActor fileprivate init(_ info: MonitorInfo, _ display: DisplayId) {
        self._info = info
        self.display = display
        super.init(parent: NilTreeNode.instance, adaptiveWeight: 0, index: 0)
    }

    override func getWeight(_ targetOrientation: Orientation) -> CGFloat {
        info.visibleRectPaddedByOuterGaps.getDimension(targetOrientation)
    }

    override func setWeight(_ targetOrientation: Orientation, _ newValue: CGFloat) {
        die("It's not possible to change weight of Monitor")
    }

    /// The connected ones
    @MainActor static var all: [Monitor] { Array(MonitorNodes.connected.values) }
}

/// The monitors, by their displays. A display keeps its node: wherever its screen is, and also while it's away, without its workspaces then. When
/// it's connected again, it shows what it showed before
@MainActor
enum MonitorNodes {
    /// By where they are now
    private(set) static var connected: [MonitorPosition: Monitor] = [:]
    private static var away: [DisplayId: Monitor] = [:]
    /// How many screens without a UUID of their own were connected: the number of the last one (see ``DisplayId/connection(_:)``)
    private static var connections = 0
    /// What `arrange` found last. What is asked of the screens again and again, in one session and for each workspace, gets the same answer
    private static var lastArrangement: MonitorArrangement? = nil

    /// The screens as the nodes were matched to them, not as they are now
    static var arrangement: MonitorArrangement {
        if let lastArrangement { return lastArrangement }
        let screens = globalUnsortedMonitorInfos
        arrange(screens.isEmpty ? [mainMonitorInfo] : screens) // Always one, see mainMonitorInfo
        return lastArrangement.orDie()
    }

    /// The monitor at `position`. If there is none, the screens may have changed. If there still is none, the position is of a screen that is
    /// gone: the closest one
    static func node(at position: MonitorPosition) -> Monitor {
        if let node = connected[position] { return node }
        arrange(globalUnsortedMonitorInfos)
        return connected[position] ?? arrangement.monitors.minByOrDie { $0.info.position.distance(to: position) }
    }

    static func arrangeIfNeeded(_ screens: [MonitorInfo] = globalUnsortedMonitorInfos) {
        let isUpToDate = screens.count == connected.count && screens.allSatisfy { screen in
            connected[screen.position]?.info.isSameScreen(as: screen) == true
        }
        if !isUpToDate { arrange(screens) }
    }

    /// Matches the nodes to the screens, and puts every workspace on the monitor where it belongs now.
    ///
    /// It knows nothing of the focus and makes no workspace: getters call it too (``node(at:)``), also the one that gives the focus its first
    /// value, and the one that finds the place of a new workspace
    private static func arrange(_ screens: [MonitorInfo]) {
        if screens.isEmpty { return } // Between two configurations of the displays
        let start = ContinuousClock.now
        var others = away
        for monitor in connected.values { others[monitor.display] = monitor }
        connected = [:]
        var displays: Set<DisplayId> = []
        for screen in screens where connected[screen.position] == nil {
            let display = DisplayId(uuidOf: screen.cgDisplayId).flatMap { displays.insert($0).inserted ? $0 : nil } ?? connection(of: screen, among: others)
            let monitor = others.removeValue(forKey: display) ?? Monitor(screen, display)
            if away[display] != nil { monitor.getWorkspacesContainerOrCreate().spaceWhenTheFocusLeft = .desktop }
            monitor._info = screen
            connected[screen.position] = monitor
        }
        away = others.filter { $0.key.isLasting } // Nobody comes back for the others
        lastArrangement = MonitorArrangement(connected.values)
        let moved = Workspace.placeWorkspaces()
        log(moved: moved, .now - start)
    }

    /// A screen without a UUID of its own is the one that it was, as long as it's connected
    /// - Parameter others: the nodes that no screen has yet
    private static func connection(of screen: MonitorInfo, among others: [DisplayId: Monitor]) -> DisplayId {
        let known = others.filter { !$0.key.isLasting && $0.value.info.cgDisplayId == screen.cgDisplayId }
            .min { $0.value.info.position.distance(to: screen.position) < $1.value.info.position.distance(to: screen.position) }
        if let known { return known.key }
        connections += 1
        return .connection(connections)
    }

    /// Measured on 2026-12-25 with a debug build on a busy Mac (load 70): 15 of 31 workspaces change the monitor in 0.3 ms, the slowest of a hundred
    /// times in 0.9 ms. A UUID takes 0.02 ms, the slowest one of 200 took 4.8 ms. The limit is above both of the slowest together
    private static let slow: Duration = .milliseconds(10)

    private static func log(moved: Int, _ duration: Duration) {
        func names(_ monitors: some Collection<Monitor>) -> String { monitors.map(\.info.name).sorted().joined(separator: ", ") }
        let message = "monitors: connected=[\(names(connected.values))] away=[\(names(away.values))] workspacesMoved=\(moved) us=\(Int(duration / .microseconds(1)))"
        if duration > slow {
            perfLogger.error("slow: \(message, privacy: .public)")
        } else {
            perfLogger.notice("\(message, privacy: .public)")
        }
    }

    /// Only for the tests: a monitor of another test isn't known anymore
    static func forgetThoseThatAreAway() { away = [:] }
    /// Only for the tests: as at the start of the process. A number of a connection doesn't come back even then
    static func forgetAll() { (connected, away, lastArrangement) = ([:], [:], nil) }
}

/// The connected monitors, from the left to the right
@MainActor
struct MonitorArrangement {
    let monitors: [Monitor]
    let infos: [MonitorInfo]
    let main: Monitor

    fileprivate init(_ monitors: some Collection<Monitor>) {
        self.monitors = monitors.sortedBy([\.info.rect.minX, \.info.rect.minY])
        infos = self.monitors.map(\.info)
        let mainPosition = infos.main.orDie().position
        main = self.monitors.first { $0.info.position == mainPosition }.orDie()
    }
}

extension MonitorInfo {
    @MainActor var visibleWorkspace: Workspace { // todo revisit this API
        let monitor = toMonitorOrRearrangeMonitors()
        return monitor.getWorkspacesContainerOrCreate().getVisibleWorkspaceOrCreate()
    }

    @MainActor func toMonitorOrRearrangeMonitors() -> Monitor { MonitorNodes.node(at: position) }

    @MainActor func setVisibleWorkspace(_ workspace: Workspace) -> Bool { // todo revisit this API (new name: setVisibleWorkspace)
        let container = toMonitorOrRearrangeMonitors().getWorkspacesContainerOrCreate()
        return container.setVisibleWorkspace(workspace)
    }

    /// The user wants the workspace on this monitor, which is its home from now on (see ``Workspace/home``). It comes from the monitor that it's on,
    /// which shows another one if it showed this one. If the one whose place it takes had the focus, it gets it: nobody sees the other
    /// one anymore
    /// - Returns: false if the settings assign the workspace to another monitor: nothing changes
    @MainActor func takeWorkspace(_ workspace: Workspace) -> Bool {
        let monitor = toMonitorOrRearrangeMonitors()
        let source = workspace.nodeMonitor
        let leavesItsPlace = workspace.isVisible && source !== monitor
        let focused = globalFocus.workspace
        let takesThePlaceOfTheFocus = focused != workspace && focused.isVisible && focused.nodeMonitor === monitor
        guard setVisibleWorkspace(workspace) else { return false }
        if source !== monitor { workspace.home = monitor.display }
        if leavesItsPlace { _ = source?.getWorkspacesContainerOrCreate().showAnotherWorkspace() }
        return !takesThePlaceOfTheFocus || workspace.focusWorkspace()
    }
}

/// The monitors follow the screens: one was added or removed, changed its resolution or its Dock, or took the place of
/// another one. The external display is unplugged and the built-in one opened: both are the only screen, at (0, 0), and
/// only the displays tell them apart. The Dock and the menu bar settle after the screen: the visible rect of
/// the first notification may not be the last one.
///
/// A step of every session, before what depends on where the workspaces are (see `refreshModel_nonCancellable()`)
@MainActor func gcMonitors(_ infos: [MonitorInfo] = globalUnsortedMonitorInfos) {
    MonitorNodes.arrangeIfNeeded(infos)
    // Not only after a change that is seen here: a getter may have arranged the monitors before (see ``MonitorNodes/node(at:)``)
    let focused = globalFocus.workspace
    if !focused.isVisible { _ = focused.nodeMonitor?.getWorkspacesContainerOrCreate().setVisibleWorkspace(focused) }
    for monitor in Monitor.all { monitor.getWorkspacesContainerOrCreate().showTheWorkspaceThatIsBack(focused: focused) }
}

extension MonitorInfo {
    fileprivate func isSameScreen(as other: MonitorInfo) -> Bool {
        cgDisplayId == other.cgDisplayId && rect == other.rect && visibleRect == other.visibleRect && name == other.name && isMain == other.isMain &&
            monitorAppKitNsScreenScreensId == other.monitorAppKitNsScreenScreensId
    }
}
