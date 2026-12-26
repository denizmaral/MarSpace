import Common

/// Where actions run: a shortcut, or an event (a window rule, an automation). It decides the defaults: a shortcut toggles
/// the fullscreen, an event makes the window fullscreen (it may run again for a window that already is)
enum ActionContext {
    case shortcut, event
}

/// The kind of an action, to choose one. Each kind has the parameters of its action
enum ActionKind: String, CaseIterable, Identifiable {
    case focus, cycleFocus, focusBackAndForth, focusMonitor, move, swap, joinWith, resize, resizeThrough, moveWindowToMonitor
    case workspace, workspaceBackAndForth, moveWindowToWorkspace, summonWorkspace, moveWorkspaceToMonitor
    case workspaceLayout, layout, fullscreen, pin, popOut, tileFloatingWindows, flattenWorkspaceTree, balanceSizes
    case minimizeWindow, closeWindow, closeAllWindowsButCurrent
    case search, enterMode, reloadSettings, moveMouse, volume, custom

    var id: Self { self }

    var title: String {
        switch self {
            case .focus: "Focus a window"
            case .cycleFocus: "Cycle through the windows"
            case .focusBackAndForth: "Focus the last focused window"
            case .focusMonitor: "Focus another monitor"
            case .move: "Move the window"
            case .swap: "Swap with a window"
            case .joinWith: "Join with a window"
            case .resize: "Resize the window"
            case .resizeThrough: "Switch through sizes"
            case .moveWindowToMonitor: "Move the window to another monitor"
            case .workspace: "Go to a workspace"
            case .workspaceBackAndForth: "Go to the previous workspace"
            case .moveWindowToWorkspace: "Move the window to a workspace"
            case .summonWorkspace: "Bring a workspace to this monitor"
            case .moveWorkspaceToMonitor: "Move the workspace to another monitor"
            case .workspaceLayout: "Switch the workspace layout"
            case .layout: "Change the layout"
            case .fullscreen: "Fullscreen"
            case .pin: "Pin the floating window"
            case .popOut: "Pop the window out"
            case .tileFloatingWindows: "Tile all floating windows"
            case .flattenWorkspaceTree: "Reset the layout of the workspace"
            case .balanceSizes: "Balance the window sizes"
            case .minimizeWindow: "Minimize the window"
            case .closeWindow: "Close the window"
            case .closeAllWindowsButCurrent: "Close the other windows"
            case .search: "Search for windows, workspaces and commands"
            case .enterMode: "Switch to a mode"
            case .reloadSettings: "Reload the settings"
            case .moveMouse: "Move the mouse"
            case .volume: "Change the volume"
            case .custom: "Custom command…"
        }
    }

    /// All that can be chosen, in the order in which it's offered. Settings apply right away: reloading them is only kept for existing shortcuts
    static let sections: [(title: String, kinds: [ActionKind])] = [
        ("Focus", [.focus, .cycleFocus, .focusBackAndForth, .focusMonitor]),
        ("Move and resize", [.move, .swap, .joinWith, .resize, .resizeThrough, .balanceSizes, .moveWindowToMonitor]),
        ("Workspaces", [.workspace, .workspaceBackAndForth, .moveWindowToWorkspace, .summonWorkspace, .moveWorkspaceToMonitor]),
        ("Layout", [.workspaceLayout, .layout, .fullscreen, .pin, .popOut, .tileFloatingWindows, .flattenWorkspaceTree]),
        ("Minimize and close", [.minimizeWindow, .closeWindow, .closeAllWindowsButCurrent]),
        ("More", [.search, .enterMode, .moveMouse, .volume, .custom]),
    ]

    /// Only shortcuts that exist already have them
    static let notOffered = allCases.filter { kind in !sections.contains { $0.kinds.contains(kind) } }

    /// What it offers: one for each of its values, if they have names, else the one that stands for it
    func offeredActions(modes: [String], workspaces: [String], context: ActionContext, previous: Action? = nil) -> [Action] {
        if Self.notOffered.contains(self) { return [] }
        return namedActions(modes: modes, workspaces: workspaces, context: context)
            ?? [standardAction(previous: previous, mode: modes.first ?? mainModeId, workspace: workspaces.first ?? "", context: context)]
    }

    /// Else the kind is what is found, and what can be set is set once it's chosen
    var hasNamedValues: Bool { namedActions(modes: [], workspaces: [], context: .shortcut) != nil }

    /// What is to be replaced stands for its kind, with all that is set
    func standardAction(previous: Action?, mode: String, workspace: String, context: ActionContext) -> Action {
        previous.flatMap { ActionKind($0) == self ? $0 : nil } ?? defaultAction(previous: previous, mode: mode, workspace: workspace, context: context)
    }

    init(_ action: Action) {
        self = switch action {
            case .focus: .focus
            case .cycleFocus: .cycleFocus
            case .focusBackAndForth: .focusBackAndForth
            case .focusMonitor: .focusMonitor
            case .move: .move
            case .swap: .swap
            case .joinWith: .joinWith
            case .resize: .resize
            case .resizeThrough: .resizeThrough
            case .moveWindowToMonitor: .moveWindowToMonitor
            case .workspace, .toggleWorkspace: .workspace
            case .workspaceBackAndForth: .workspaceBackAndForth
            case .moveWindowToWorkspace, .moveWindowToWorkspaceAndFollow: .moveWindowToWorkspace
            case .summonWorkspace: .summonWorkspace
            case .moveWorkspaceToMonitor: .moveWorkspaceToMonitor
            case .workspaceLayout: .workspaceLayout
            case .layout: .layout
            case .fullscreen, .enterFullscreen, .exitFullscreen: .fullscreen
            case .pin: .pin
            case .popOut: .popOut
            case .tileFloatingWindows: .tileFloatingWindows
            case .flattenWorkspaceTree: .flattenWorkspaceTree
            case .balanceSizes: .balanceSizes
            case .minimizeWindow: .minimizeWindow
            case .closeWindow: .closeWindow
            case .closeAllWindowsButCurrent: .closeAllWindowsButCurrent
            case .search: .search
            case .enterMode: .enterMode
            case .reloadSettings: .reloadSettings
            case .moveMouse: .moveMouse
            case .volume: .volume
            case .custom: .custom
        }
    }

    /// The action of the kind with sensible parameters. A custom command starts with the command line of the
    /// action that it replaces
    private func defaultAction(previous: Action?, mode: String, workspace: String, context: ActionContext) -> Action {
        switch self {
            case .focus: .focus(.left)
            case .cycleFocus: .cycleFocus(.next)
            case .focusBackAndForth: .focusBackAndForth
            case .focusMonitor: .focusMonitor(.next)
            case .move: .move(.left)
            case .swap: .swap(.left)
            case .joinWith: .joinWith(.left)
            case .resize: .resize(.smart, .add(Action.step))
            case .resizeThrough: .resizeThrough(.width, [.third, .half, .twoThirds]) // The ones that niri begins with
            case .moveWindowToMonitor: .moveWindowToMonitor(.next, follows: context == .shortcut) // A rule moves a window without the user
            case .workspace: .workspace(workspace)
            case .workspaceBackAndForth: .workspaceBackAndForth
            case .moveWindowToWorkspace: .moveWindowToWorkspace(workspace)
            case .summonWorkspace: .summonWorkspace(workspace)
            case .moveWorkspaceToMonitor: .moveWorkspaceToMonitor(.next, wrapAround: true)
            case .workspaceLayout: .workspaceLayout(WorkspaceLayout.allCases)
            case .layout: .layout([.tiles, .accordion])
            case .fullscreen: context == .shortcut ? .fullscreen(.marSpace) : .enterFullscreen(.marSpace)
            case .pin: context == .shortcut ? .pin(.toggle) : .pin(.on) // A rule pins the window that has just appeared
            case .popOut: context == .shortcut ? .popOut(.toggle) : .popOut(.on)
            case .tileFloatingWindows: .tileFloatingWindows
            case .flattenWorkspaceTree: .flattenWorkspaceTree
            case .balanceSizes: .balanceSizes
            case .minimizeWindow: .minimizeWindow
            case .closeWindow: .closeWindow
            case .closeAllWindowsButCurrent: .closeAllWindowsButCurrent
            case .search: .search
            case .enterMode: .enterMode(mode)
            case .reloadSettings: .reloadSettings
            case .moveMouse: .moveMouse(.windowLazyCenter)
            case .volume: .volume(.up)
            case .custom: .custom(previous?.commandLine ?? "")
        }
    }

    /// One for each value that has a name of its own ("Focus left", "Go to workspace T"), so that it's found by that name. nil: there is only the
    /// default one, what can be set is set once it's chosen
    private func namedActions(modes: [String], workspaces: [String], context: ActionContext) -> [Action]? {
        switch self {
            case .focus: CardinalDirection.allCases.map(Action.focus)
            case .cycleFocus: Action.Cycle.allCases.map(Action.cycleFocus)
            case .focusMonitor: Action.MonitorStep.allCases.map(Action.focusMonitor)
            case .move: CardinalDirection.allCases.map(Action.move)
            case .swap: CardinalDirection.allCases.map(Action.swap)
            case .joinWith: CardinalDirection.allCases.map(Action.joinWith)
            case .resize: [.resize(.smart, .add(Action.step)), .resize(.smart, .subtract(Action.step))]
            case .moveWindowToMonitor: Action.MonitorStep.allCases.map { .moveWindowToMonitor($0, follows: context == .shortcut) }
            case .workspace: workspaces.map(Action.workspace)
            case .moveWindowToWorkspace: workspaces.map(Action.moveWindowToWorkspace)
            case .summonWorkspace: workspaces.map(Action.summonWorkspace)
            case .moveWorkspaceToMonitor: Action.MonitorStep.allCases.map { .moveWorkspaceToMonitor($0, wrapAround: true) }
            case .fullscreen: Action.FullscreenKind.allCases.map(context == .shortcut ? Action.fullscreen : Action.enterFullscreen)
            case .enterMode: modes.map(Action.enterMode)
            case .volume: Action.VolumeStep.allCases.map(Action.volume)
            case .resizeThrough, .focusBackAndForth, .workspaceBackAndForth, .workspaceLayout, .layout, .pin, .popOut, .tileFloatingWindows, .flattenWorkspaceTree, .balanceSizes,
                 .minimizeWindow, .closeWindow, .closeAllWindowsButCurrent, .search, .reloadSettings, .moveMouse, .custom: nil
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
            case .focusMonitor(let step): "Focus the \(step.word) monitor"
            case .move(let direction): "Move \(direction.rawValue)"
            case .swap(let direction): "Swap with the window \(direction == .left || direction == .right ? "on the \(direction.rawValue)" : direction == .up ? "above" : "below")"
            case .joinWith(let direction): "Join with \(direction.rawValue)"
            case .resize(let dimension, .add(let value)): "Grow \(dimension.words) by \(value)"
            case .resize(let dimension, .subtract(let value)): "Shrink \(dimension.words) by \(value)"
            case .resize(let dimension, .set(let value)): "Set \(dimension.words) to \(value)"
            case .resizeThrough(let dimension, let shares):
                "Switch \(dimension.words) through " + Action.SizeShare.allCases.filter(shares.contains).map(\.title).joined(separator: " / ")
            case .moveWindowToMonitor(let step, let follows): "Move the window to the \(step.word) monitor" + (follows ? " and go there" : "")
            case .workspace(let name): "Go to workspace \(name)"
            case .toggleWorkspace(let name): "Go to workspace \(name), or back"
            case .workspaceBackAndForth: "Previous workspace"
            case .moveWindowToWorkspace(let name): "Move the window to workspace \(name)"
            case .moveWindowToWorkspaceAndFollow(let name): "Move the window to workspace \(name) and go there"
            case .summonWorkspace(let name): "Bring workspace \(name) to this monitor"
            case .moveWorkspaceToMonitor(let step, _): "Move the workspace to the \(step.word) monitor"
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
            case .minimizeWindow: "Minimize the window"
            case .closeWindow: "Close the window"
            case .closeAllWindowsButCurrent: "Close the other windows"
            case .search: "Search for windows, workspaces and commands"
            case .enterMode(let name): "Switch to the \(name) mode"
            case .reloadSettings: "Reload the settings"
            case .moveMouse: "Move the mouse"
            case .volume(.up): "Turn the volume up"
            case .volume(.down): "Turn the volume down"
            case .volume(.toggleMute): "Mute the sound, or turn it on again"
            case .custom(let line): line.isEmpty ? ActionKind.custom.title : line
        }
    }
}

extension Action.MonitorStep {
    fileprivate var word: String { self == .next ? "next" : "previous" }
}

extension Action.SizeShare {
    var title: String {
        switch self {
            case .quarter: "¼"
            case .third: "⅓"
            case .half: "½"
            case .twoThirds: "⅔"
            case .threeQuarters: "¾"
            case .full: "Full"
        }
    }
}

extension ResizeCmdArgs.Dimension {
    /// "Grow … by 50"
    fileprivate var words: String {
        switch self {
            case .width: "the width"
            case .height: "the height"
            case .smart: "the window"
            case .smartOpposite: "the window crosswise"
        }
    }
}

extension Action {
    /// The workspace that it goes to, or moves the window to
    var workspace: String? {
        switch self {
            case .workspace(let name), .toggleWorkspace(let name), .moveWindowToWorkspace(let name), .moveWindowToWorkspaceAndFollow(let name), .summonWorkspace(let name): name
            default: nil
        }
    }

    /// Without the switches beside its name: "Again goes back", "Go there too"
    var withoutSwitches: Action {
        switch self {
            case .toggleWorkspace(let name): .workspace(name)
            case .moveWindowToWorkspaceAndFollow(let name): .moveWindowToWorkspace(name)
            case .moveWindowToMonitor(let step, _): .moveWindowToMonitor(step, follows: false)
            case .moveWorkspaceToMonitor(let step, _): .moveWorkspaceToMonitor(step, wrapAround: false)
            default: self
        }
    }

    /// An SF Symbol. nil: its workspace stands for it
    var symbol: String? {
        switch self {
            case .focus(let direction): "arrow.\(direction.rawValue)"
            case .cycleFocus(let step): step == .next ? "arrow.forward.to.line" : "arrow.backward.to.line"
            case .focusBackAndForth: "arrow.uturn.backward.square"
            case .focusMonitor: "display"
            case .move(let direction): "arrow.\(direction.rawValue).square"
            case .swap: "arrow.left.arrow.right.square"
            case .joinWith: "rectangle.split.2x1"
            case .resize(_, .add): "plus.rectangle"
            case .resize(_, .subtract): "minus.rectangle"
            case .resize(_, .set): "arrow.left.and.right"
            case .resizeThrough(let dimension, _): dimension == .height ? "arrow.up.and.down.square" : "arrow.left.and.right.square"
            case .workspaceBackAndForth: "arrow.uturn.backward"
            case .moveWorkspaceToMonitor, .moveWindowToMonitor: "display.2"
            case .layout(let options): options.first == .accordion ? "square.stack" : options.first == .floating ? "macwindow.on.rectangle" : "square.grid.2x2"
            case .workspaceLayout: "rectangle.split.3x1"
            case .fullscreen, .enterFullscreen: "arrow.up.left.and.arrow.down.right"
            case .exitFullscreen: "arrow.down.right.and.arrow.up.left"
            case .pin(let state): state == .off ? "pin.slash" : "pin"
            case .popOut(let state): state == .off ? "pip.enter" : "pip.exit"
            case .tileFloatingWindows: "rectangle.split.2x1"
            case .flattenWorkspaceTree: "arrow.triangle.2.circlepath"
            case .balanceSizes: "equal"
            case .minimizeWindow: "dock.arrow.down.rectangle"
            case .closeWindow, .closeAllWindowsButCurrent: "xmark"
            case .enterMode: "switch.2"
            case .search: "magnifyingglass"
            case .reloadSettings: "arrow.clockwise"
            case .moveMouse: "cursorarrow"
            case .volume(.up): "speaker.plus"
            case .volume(.down): "speaker.minus"
            case .volume(.toggleMute): "speaker.slash"
            case .custom: "terminal"
            case .workspace, .toggleWorkspace, .moveWindowToWorkspace, .moveWindowToWorkspaceAndFollow, .summonWorkspace: nil
        }
    }
}
