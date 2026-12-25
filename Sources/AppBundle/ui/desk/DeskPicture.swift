import AppKit
import Common

/// What the UI shows of the monitors, the workspaces and their windows: a value, without references into the model. The menu bar
/// item and its panel are drawn from it alone. See dev-docs/window-architecture.md, ``Desk`` takes it
struct DeskPicture: Equatable {
    /// The letter of the binding mode, if it isn't the main one
    var mode: String? = nil
    /// In the order of the monitors
    var monitors: [MonitorPicture] = []
    /// In the order of the workspaces
    var workspaces: [WorkspacePicture] = []

    var focusedWorkspace: WorkspacePicture? { workspaces.first(where: \.isFocused) }

    /// On which the look is seen while it's changed: the one that has the focus, unless it's empty
    var workspaceOfTheLook: WorkspacePicture? {
        if let focusedWorkspace, !focusedWorkspace.windows.isEmpty { return focusedWorkspace }
        return workspaces.filter { !$0.windows.isEmpty }.max { $0.windows.count < $1.windows.count } ?? focusedWorkspace
    }

    /// - Parameter index: in ``monitors``
    func workspace(shownOnMonitor index: Int) -> WorkspacePicture? { workspaces.first { $0.isVisible && $0.monitorIndex == index } }

    /// What a workspace does that is dropped on a monitor: it's shown there. A monitor that is gone meanwhile refuses it
    /// - Returns: nil: it's on that monitor already
    func drop(of workspace: String, onMonitor position: MonitorPosition) -> DeskAction? {
        let own = workspaces.first { $0.name == workspace }.flatMap { monitors.getOrNil(atIndex: $0.monitorIndex) }
        return own?.position == position ? nil : .moveWorkspace(workspace, toMonitor: position)
    }

    /// The name of the monitor that shows the workspace. nil if none does, or if there is only one: nothing to tell apart
    func nameOfMonitor(showing workspace: WorkspacePicture) -> String? {
        monitors.count > 1 && workspace.isVisible ? monitors.getOrNil(atIndex: workspace.monitorIndex)?.name : nil
    }

    /// The binding mode and the workspace that each monitor shows: "(R) *T │ [M]". The star is the focus, if there is more than one monitor, the brackets
    /// are a window in the fullscreen of MarSpace
    var text: String {
        (mode.map { "(\($0)) " } ?? "") + monitors.indices.compactMap { index in
            workspace(shownOnMonitor: index).map { workspace in
                (workspace.isFocused && monitors.count > 1 ? "*" : "") + (workspace.hasFullscreenWindows ? "[\(workspace.name)]" : workspace.name)
            }
        }.joined(separator: " │ ")
    }
}

struct MonitorPicture: Equatable {
    let name: String
    var position = MonitorPosition.ofMainMonitor
    /// Of the part without the menu bar and the Dock, in which the places are
    var size = CGSize.zero
}

struct WorkspacePicture: Equatable {
    let name: String
    /// The monitor that shows it, or would show it: its index in ``DeskPicture/monitors``
    var monitorIndex: Int = 0
    var isFocused: Bool = false
    var isVisible: Bool = false
    let isEffectivelyEmpty: Bool
    var layout = WorkspaceLayout.tiling
    /// The settings keep it on its monitor: it can't be moved to another one
    var isAssignedToMonitor: Bool = false
    /// See ``Workspace/windowsOfThePanel``, in this order: that of the layout. A change of the focus moves nothing
    var windows: [WindowPicture] = []
    /// See ``Workspace/windowsFrontToBack``. Of the focused workspace, and of those that have the places
    var frontToBack: [OpaqueWindowId] = []
    /// See ``Workspace/placesOfTheWindows(pixels:)``. nil: nobody asked for them (``Desk/watch(_:pixels:)``)
    var places: [OpaqueWindowId: CGRect]? = nil

    /// The apps of the windows, each one once
    var appBundleUrls: [URL] { windows.compactMap(\.appBundleUrl).eachOnce }
    var appNames: [String] { windows.compactMap(\.appName).eachOnce }

    var hasFullscreenWindows: Bool { windows.contains(where: \.isFullscreen) }

    /// The menu bar panel and the strips of the menu bar item (pills, dots) leave out the workspaces that are empty and
    /// not shown: the persistent ones are just noise there
    var isListed: Bool { !isEffectivelyEmpty || isVisible || isFocused }
}

extension Array where Element: Equatable {
    /// In the order in which they come first
    fileprivate var eachOnce: Self { reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}

struct WindowPicture: Equatable {
    let id: OpaqueWindowId
    var appName: String? = nil
    var appBundleUrl: URL? = nil
    /// The fullscreen of MarSpace, not the one of macOS
    var isFullscreen: Bool = false
}

/// Of which workspaces the picture has the places of the windows, and how exactly
struct PlacesOfThePicture: Equatable {
    enum Workspaces { case focused, all }

    var workspaces: Workspaces
    /// Of the largest workspace that is drawn somewhere
    var pixels: CGSize
    /// nil: those of the engine
    var gaps: Gaps? = nil
}

extension PlacesOfThePicture {
    /// What serves all of them. nil: nobody asks
    init?(all: [Self]) {
        guard let width = all.map(\.pixels.width).max(), let height = all.map(\.pixels.height).max() else { return nil }
        self.init(
            workspaces: all.contains { $0.workspaces == .all } ? .all : .focused, pixels: CGSize(width: width, height: height),
            gaps: all.lazy.compactMap(\.gaps).first,
        )
    }
}

extension DeskPicture {
    /// The picture that the desk will have after the action: its change is tried, with the steps that follow it in the session
    ///
    /// - Returns: nil if nothing would change (``DeskAction/changeTheTrees()``)
    @MainActor
    static func after(_ action: DeskAction, places: PlacesOfThePicture?) -> DeskPicture? {
        tryOut(Workspace.all) { // A pinned window goes on to the workspace that is shown
            guard action.changeTheTrees() else { return nil }
            settleWorkspaces()
            settleWindows()
            return now(places: places)
        }
    }

    /// - Parameter places: nil: they aren't needed
    @MainActor
    static func now(places: PlacesOfThePicture?) -> DeskPicture {
        let monitors = globalSortedMonitorInfos
        let focused = globalFocus.workspace
        return DeskPicture(
            mode: activeMode?.takeIf { $0 != mainModeId }?.first.map { $0.uppercased() },
            monitors: monitors.map { MonitorPicture(name: $0.name, position: $0.position, size: $0.visibleRect.size) },
            workspaces: Workspace.all.map { workspace in
                let position = workspace.workspaceMonitorInfo.position
                let isFocused = workspace == focused
                let isWatched = places.map { $0.workspaces == .all || isFocused } ?? false
                return WorkspacePicture(
                    name: workspace.name,
                    monitorIndex: monitors.firstIndex { $0.position == position } ?? 0,
                    isFocused: isFocused,
                    isVisible: workspace.isVisible,
                    isEffectivelyEmpty: workspace.isEffectivelyEmpty,
                    layout: workspace.workspaceLayout,
                    isAssignedToMonitor: workspace.forceAssignedMonitorInfo != nil,
                    windows: workspace.windowsOfThePanel.map {
                        WindowPicture(
                            id: $0.windowId, appName: $0.app.name, appBundleUrl: ($0.app as? MacApp)?.bundleUrl,
                            isFullscreen: $0.isFullscreen,
                        )
                    },
                    frontToBack: isFocused || isWatched ? workspace.windowsFrontToBack.map(\.windowId) : [],
                    places: isWatched ? places.map { workspace.placesOfTheWindows(pixels: $0.pixels, gaps: $0.gaps) } : nil,
                )
            },
        )
    }
}
