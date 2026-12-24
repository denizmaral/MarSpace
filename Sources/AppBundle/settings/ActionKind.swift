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
    case search, enterMode, reloadSettings, moveMouse, custom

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
            case .search: "Search for a window or a workspace"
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
        [.search, .enterMode, .moveMouse], // Settings apply right away: reloading them is only kept for existing shortcuts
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
            case .search: .search
            case .enterMode: .enterMode
            case .reloadSettings: .reloadSettings
            case .moveMouse: .moveMouse
            case .custom: .custom
        }
    }

    /// The action of the kind with sensible parameters. A custom command starts with the command line of the
    /// action that it replaces
    func defaultAction(previous: Action?, mode: String, workspace: String, context: ActionContext) -> Action {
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
            case .search: .search
            case .enterMode: .enterMode(mode)
            case .reloadSettings: .reloadSettings
            case .moveMouse: .moveMouse(.windowLazyCenter)
            case .custom: .custom(previous?.commandLine ?? "")
        }
    }
}

extension Collection<Action> {
    /// What happens, one after the other: "Pop the window out, then pin the window"
    var summary: String {
        guard let first else { return "Does nothing yet" }
        return dropFirst().reduce(first.summary) { text, action in
            let next = action.summary
            return text + ", then " + (ActionKind(action) == .custom ? next : next.prefix(1).lowercased() + next.dropFirst())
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
            case .pin(.toggle): "Pin or unpin the window"
            case .pin(.on): "Pin the window"
            case .pin(.off): "Unpin the window"
            case .popOut(.toggle): "Pop the window out or back in"
            case .popOut(.on): "Pop the window out"
            case .popOut(.off): "Pop the window back into its tile"
            case .tileFloatingWindows: "Tile all floating windows"
            case .flattenWorkspaceTree: "Reset the layout"
            case .balanceSizes: "Balance the sizes"
            case .closeWindow: "Close the window"
            case .closeAllWindowsButCurrent: "Close the other windows"
            case .search: "Search for a window or a workspace"
            case .enterMode(let name): "Switch to the \(name) mode"
            case .reloadSettings: "Reload the settings"
            case .moveMouse: "Move the mouse"
            case .custom(let line): line
        }
    }
}

extension Action {
    /// The workspace that it goes to, or moves the window to
    var workspace: String? {
        switch self {
            case .workspace(let name), .toggleWorkspace(let name), .moveWindowToWorkspace(let name), .moveWindowToWorkspaceAndFollow(let name): name
            default: nil
        }
    }

    /// An SF Symbol. nil: its workspace stands for it
    var symbol: String? {
        switch self {
            case .focus(let direction): "arrow.\(direction.rawValue)"
            case .cycleFocus(let step): step == .next ? "arrow.forward.to.line" : "arrow.backward.to.line"
            case .focusBackAndForth: "arrow.uturn.backward.square"
            case .move(let direction): "arrow.\(direction.rawValue).square"
            case .swap: "arrow.left.arrow.right.square"
            case .joinWith: "rectangle.split.2x1"
            case .resize(_, .add): "plus.rectangle"
            case .resize(_, .subtract): "minus.rectangle"
            case .resize(_, .set): "arrow.left.and.right"
            case .workspaceBackAndForth: "arrow.uturn.backward"
            case .moveWorkspaceToMonitor: "display.2"
            case .layout(let options): options.first == .accordion ? "square.stack" : options.first == .floating ? "macwindow.on.rectangle" : "square.grid.2x2"
            case .workspaceLayout: "rectangle.split.3x1"
            case .fullscreen, .enterFullscreen: "arrow.up.left.and.arrow.down.right"
            case .exitFullscreen: "arrow.down.right.and.arrow.up.left"
            case .pin(let state): state == .off ? "pin.slash" : "pin"
            case .popOut(let state): state == .off ? "pip.enter" : "pip.exit"
            case .tileFloatingWindows: "rectangle.split.2x1"
            case .flattenWorkspaceTree: "arrow.triangle.2.circlepath"
            case .balanceSizes: "equal"
            case .closeWindow, .closeAllWindowsButCurrent: "xmark"
            case .enterMode: "switch.2"
            case .search: "magnifyingglass"
            case .reloadSettings: "arrow.clockwise"
            case .moveMouse: "cursorarrow"
            case .custom: "terminal"
            case .workspace, .toggleWorkspace, .moveWindowToWorkspace, .moveWindowToWorkspaceAndFollow: nil
        }
    }
}
