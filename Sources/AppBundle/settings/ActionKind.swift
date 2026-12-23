import Common

/// Where actions run: a shortcut, or an event (a window rule, an automation). It decides the defaults: a shortcut toggles
/// the fullscreen, an event makes the window fullscreen (it may run again for a window that already is)
enum ActionContext {
    case shortcut, event
}

/// The kind of an action, for the picker. Each kind has the parameters of its action
enum ActionKind: String, CaseIterable, Identifiable {
    case focus, cycleFocus, focusBackAndForth, move, swap, joinWith, resize
    case workspace, workspaceBackAndForth, moveWindowToWorkspace, moveWorkspaceToMonitor
    case workspaceLayout, layout, fullscreen, pin, popOut, tileFloatingWindows, flattenWorkspaceTree, balanceSizes
    case closeWindow, closeAllWindowsButCurrent
    case enterMode, reloadSettings, moveMouse, custom

    var id: Self { self }

    var title: String {
        switch self {
            case .focus: "Focus a window"
            case .cycleFocus: "Cycle through the windows"
            case .focusBackAndForth: "Focus the last focused window"
            case .move: "Move the window"
            case .swap: "Swap with a window"
            case .joinWith: "Join with a window"
            case .resize: "Resize the window"
            case .workspace: "Go to a workspace"
            case .workspaceBackAndForth: "Go to the previous workspace"
            case .moveWindowToWorkspace: "Move the window to a workspace"
            case .moveWorkspaceToMonitor: "Move the workspace to a monitor"
            case .workspaceLayout: "Switch the workspace layout"
            case .layout: "Change the layout"
            case .fullscreen: "Fullscreen"
            case .pin: "Pin the floating window"
            case .popOut: "Pop the window out"
            case .tileFloatingWindows: "Tile all floating windows"
            case .flattenWorkspaceTree: "Reset the layout of the workspace"
            case .balanceSizes: "Balance the window sizes"
            case .closeWindow: "Close the window"
            case .closeAllWindowsButCurrent: "Close the other windows"
            case .enterMode: "Switch to a mode"
            case .reloadSettings: "Reload the settings"
            case .moveMouse: "Move the mouse"
            case .custom: "Custom command…"
        }
    }

    /// Their parameters go on a line of their own
    ///
    /// - Parameter context: a shortcut has a switch next to the workspace (go back, go there too), an event does not
    func hasWideParameters(in context: ActionContext) -> Bool {
        switch self {
            case .resize, .moveWorkspaceToMonitor, .fullscreen, .moveMouse, .custom: true
            case .workspace, .moveWindowToWorkspace: context == .shortcut
            default: false
        }
    }

    /// Separators in the menu
    static let groups: [[ActionKind]] = [
        [.focus, .cycleFocus, .focusBackAndForth],
        [.move, .swap, .joinWith, .resize],
        [.workspace, .workspaceBackAndForth, .moveWindowToWorkspace, .moveWorkspaceToMonitor],
        [.workspaceLayout, .layout, .fullscreen, .pin, .popOut, .tileFloatingWindows, .flattenWorkspaceTree, .balanceSizes],
        [.closeWindow, .closeAllWindowsButCurrent],
        [.enterMode, .moveMouse], // Settings apply right away: reloading them is only kept for existing shortcuts
        [.custom],
    ]

    init(_ action: Action) {
        self = switch action {
            case .focus: .focus
            case .cycleFocus: .cycleFocus
            case .focusBackAndForth: .focusBackAndForth
            case .move: .move
            case .swap: .swap
            case .joinWith: .joinWith
            case .resize: .resize
            case .workspace, .toggleWorkspace: .workspace
            case .workspaceBackAndForth: .workspaceBackAndForth
            case .moveWindowToWorkspace, .moveWindowToWorkspaceAndFollow: .moveWindowToWorkspace
            case .moveWorkspaceToMonitor: .moveWorkspaceToMonitor
            case .workspaceLayout: .workspaceLayout
            case .layout: .layout
            case .fullscreen, .enterFullscreen, .exitFullscreen: .fullscreen
            case .pin: .pin
            case .popOut: .popOut
            case .tileFloatingWindows: .tileFloatingWindows
            case .flattenWorkspaceTree: .flattenWorkspaceTree
            case .balanceSizes: .balanceSizes
            case .closeWindow: .closeWindow
            case .closeAllWindowsButCurrent: .closeAllWindowsButCurrent
            case .enterMode: .enterMode
            case .reloadSettings: .reloadSettings
            case .moveMouse: .moveMouse
            case .custom: .custom
        }
    }

    /// The action of the kind with sensible parameters. A custom command starts with the command line of the previous action
    func defaultAction(previous: Action, mode: String, workspace: String, context: ActionContext) -> Action {
        switch self {
            case .focus: .focus(.left)
            case .cycleFocus: .cycleFocus(.next)
            case .focusBackAndForth: .focusBackAndForth
            case .move: .move(.left)
            case .swap: .swap(.left)
            case .joinWith: .joinWith(.left)
            case .resize: .resize(.smart, .add(50))
            case .workspace: .workspace(workspace)
            case .workspaceBackAndForth: .workspaceBackAndForth
            case .moveWindowToWorkspace: .moveWindowToWorkspace(workspace)
            case .moveWorkspaceToMonitor: .moveWorkspaceToMonitor(.next, wrapAround: true)
            case .workspaceLayout: .workspaceLayout(WorkspaceLayout.allCases)
            case .layout: .layout([.tiles, .accordion])
            case .fullscreen: context == .shortcut ? .fullscreen(.marSpace) : .enterFullscreen(.marSpace)
            case .pin: context == .shortcut ? .pin(.toggle) : .pin(.on) // A rule pins the window that has just appeared
            case .popOut: context == .shortcut ? .popOut(.toggle) : .popOut(.on)
            case .tileFloatingWindows: .tileFloatingWindows
            case .flattenWorkspaceTree: .flattenWorkspaceTree
            case .balanceSizes: .balanceSizes
            case .closeWindow: .closeWindow
            case .closeAllWindowsButCurrent: .closeAllWindowsButCurrent
            case .enterMode: .enterMode(mode)
            case .reloadSettings: .reloadSettings
            case .moveMouse: .moveMouse(.windowLazyCenter)
            case .custom: .custom(previous.commandLine)
        }
    }
}

extension Action {
    /// For a list: e.g. "Focus left", "Go to workspace T"
    var summary: String {
        switch self {
            case .focus(let direction): "Focus \(direction.rawValue)"
            case .cycleFocus(let step): step == .next ? "Focus the next window" : "Focus the previous window"
            case .focusBackAndForth: "Focus the last focused window"
            case .move(let direction): "Move \(direction.rawValue)"
            case .swap(let direction): "Swap with the window \(direction == .left || direction == .right ? "on the \(direction.rawValue)" : direction == .up ? "above" : "below")"
            case .joinWith(let direction): "Join with \(direction.rawValue)"
            case .resize(let dimension, .add(let value)): "Grow \(dimension.rawValue) by \(value)"
            case .resize(let dimension, .subtract(let value)): "Shrink \(dimension.rawValue) by \(value)"
            case .resize(let dimension, .set(let value)): "Set \(dimension.rawValue) to \(value)"
            case .workspace(let name): "Go to workspace \(name)"
            case .toggleWorkspace(let name): "Go to workspace \(name), or back"
            case .workspaceBackAndForth: "Previous workspace"
            case .moveWindowToWorkspace(let name): "Move the window to workspace \(name)"
            case .moveWindowToWorkspaceAndFollow(let name): "Move the window to workspace \(name) and go there"
            case .moveWorkspaceToMonitor(let step, _): step == .next ? "Move the workspace to the next monitor" : "Move the workspace to the previous monitor"
            case .layout(let options): "Layout: " + options.map(\.rawValue).joined(separator: " / ")
            case .workspaceLayout(let layouts): "Workspace layout: " + layouts.map(\.rawValue).joined(separator: " / ")
            case .fullscreen(.marSpace): "Fullscreen"
            case .fullscreen(.macOSNative): "macOS fullscreen"
            case .enterFullscreen(.marSpace): "Enter fullscreen"
            case .enterFullscreen(.macOSNative): "Enter macOS fullscreen"
            case .exitFullscreen(.marSpace): "Exit fullscreen"
            case .exitFullscreen(.macOSNative): "Exit macOS fullscreen"
            case .pin(.toggle): "Pin or unpin the floating window"
            case .pin(.on): "Pin the floating window: on every workspace"
            case .pin(.off): "Unpin the window"
            case .popOut(.toggle): "Pop the window out or back in"
            case .popOut(.on): "Pop the window out: floating in the middle of the screen"
            case .popOut(.off): "Pop the window back into its tile"
            case .tileFloatingWindows: "Tile all floating windows"
            case .flattenWorkspaceTree: "Reset the layout"
            case .balanceSizes: "Balance the sizes"
            case .closeWindow: "Close the window"
            case .closeAllWindowsButCurrent: "Close the other windows"
            case .enterMode(let name): "Switch to the \(name) mode"
            case .reloadSettings: "Reload the settings"
            case .moveMouse: "Move the mouse"
            case .custom(let line): line
        }
    }
}
