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

    /// The name of the monitor that shows the workspace. nil if none does, or if there is only one: nothing to tell apart
    func nameOfMonitor(showing workspace: WorkspacePicture) -> String? {
        monitors.count > 1 && workspace.isVisible ? monitors.getOrNil(atIndex: workspace.monitorIndex)?.name : nil
    }

    /// The binding mode and the workspace that each monitor shows: "(R) *T │ [M]". The star is the focus, if there is more than one monitor, the brackets
    /// are a window in the fullscreen of MarSpace
    var text: String {
        (mode.map { "(\($0)) " } ?? "") + monitors.indices.compactMap { index in
            workspaces.first { $0.isVisible && $0.monitorIndex == index }.map { workspace in
                (workspace.isFocused && monitors.count > 1 ? "*" : "") + (workspace.hasFullscreenWindows ? "[\(workspace.name)]" : workspace.name)
            }
        }.joined(separator: " │ ")
    }
}

struct MonitorPicture: Equatable {
    let name: String
}

struct WorkspacePicture: Equatable {
    let name: String
    /// The monitor that shows it, or would show it: its index in ``DeskPicture/monitors``
    var monitorIndex: Int = 0
    var isFocused: Bool = false
    var isVisible: Bool = false
    let isEffectivelyEmpty: Bool
    /// See ``Workspace/windowsOfThePanel``, in this order: that of the layout. A change of the focus moves nothing
    var windows: [WindowPicture] = []
    /// See ``Workspace/windowsFrontToBack``. Of the focused workspace only: nothing shows it of another one
    var frontToBack: [OpaqueWindowId] = []
    /// See ``Workspace/placesOfTheWindows(pixels:)``. nil: nobody asked for them (``Desk/watchFocusedWorkspace(pixels:)``), or
    /// another workspace has the focus
    var places: [OpaqueWindowId: CGRect]? = nil

    /// The apps of the windows, each one once
    var appBundleUrls: [URL] {
        var urls: [URL] = []
        for window in windows {
            if let url = window.appBundleUrl, !urls.contains(url) { urls.append(url) }
        }
        return urls
    }

    var hasFullscreenWindows: Bool { windows.contains(where: \.isFullscreen) }

    /// The menu bar panel and the strips of the menu bar item (pills, dots) leave out the workspaces that are empty and
    /// not shown: the persistent ones are just noise there
    var isListed: Bool { !isEffectivelyEmpty || isVisible || isFocused }
}

struct WindowPicture: Equatable {
    let id: OpaqueWindowId
    var appName: String? = nil
    var appBundleUrl: URL? = nil
    /// The fullscreen of MarSpace, not the one of macOS
    var isFullscreen: Bool = false
}

extension DeskPicture {
    /// - Parameter pixels: of the largest map of the focused workspace that is shown somewhere. nil: the places aren't needed
    @MainActor
    static func now(pixels: CGSize?) -> DeskPicture {
        let monitors = globalSortedMonitorInfos
        let focused = globalFocus.workspace
        return DeskPicture(
            mode: activeMode?.takeIf { $0 != mainModeId }?.first.map { $0.uppercased() },
            monitors: monitors.map { MonitorPicture(name: $0.name) },
            workspaces: Workspace.all.map { workspace in
                let position = workspace.workspaceMonitorInfo.position
                let isFocused = workspace == focused
                return WorkspacePicture(
                    name: workspace.name,
                    monitorIndex: monitors.firstIndex { $0.position == position } ?? 0,
                    isFocused: isFocused,
                    isVisible: workspace.isVisible,
                    isEffectivelyEmpty: workspace.isEffectivelyEmpty,
                    windows: workspace.windowsOfThePanel.map {
                        WindowPicture(id: $0.windowId, appName: $0.app.name, appBundleUrl: ($0.app as? MacApp)?.bundleUrl, isFullscreen: $0.isFullscreen)
                    },
                    frontToBack: isFocused ? workspace.windowsFrontToBack.map(\.windowId) : [],
                    places: isFocused ? pixels.map(workspace.placesOfTheWindows) : nil,
                )
            },
        )
    }
}
