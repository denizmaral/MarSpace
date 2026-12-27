import Common

/// What a shortcut, a window rule or an automation does. The window of MarSpace edits the typed cases with pickers;
/// ``custom(_:)`` is the escape hatch for any other command line (validated by the command parser).
///
/// A typed action builds its engine command from its values (``command``), without the parser: the same commands as the
/// CLI, nothing is implemented twice
enum Action: Codable, Sendable, Hashable {
    /// At the edge of the workspace it goes on to the monitor in that direction, if there is one
    case focus(CardinalDirection)
    /// The next or the previous window of the workspace, and around at the end (Hyprland's `cyclenext`)
    case cycleFocus(Cycle)
    /// The window that had the focus before (Hyprland's `focuscurrentorlast`)
    case focusBackAndForth
    /// What is shown on the next monitor, after the last one on the first one
    case focusMonitor(MonitorStep)
    /// The window trades places with its neighbor (`swap`). At the edge of the workspace, where it has no neighbor, it goes on to the monitor
    /// in that direction, or takes the whole edge (`move`): e.g. two windows side by side are put on top of each other
    case move(CardinalDirection)
    /// The window and its neighbor change places, their containers stay as they are (Hyprland's `swapwindow`)
    case swap(CardinalDirection)
    case joinWith(CardinalDirection)
    case resize(ResizeCmdArgs.Dimension, ResizeAmount)
    /// Each time the next wider of the shares of the screen, after the widest the narrowest (niri's `switch-preset-column-width`). With a half and the
    /// full screen it's niri's `maximize-column`
    case resizeThrough(ResizeCmdArgs.Dimension, [SizeShare])
    /// To the workspace that is shown there. After the last monitor comes the first one
    /// - Parameter follows: the focus goes along
    case moveWindowToMonitor(MonitorStep, follows: Bool)
    case workspace(String)
    /// Goes to the workspace, and back to the previous one if it's already shown: the same shortcut toggles, e.g. for a
    /// workspace that is used like a scratchpad (Hyprland's `workspace_back_and_forth` and `togglespecialworkspace`)
    case toggleWorkspace(String)
    case workspaceBackAndForth
    case moveWindowToWorkspace(String)
    /// Moves the window and goes there with it (Hyprland's `movetoworkspace`; ``moveWindowToWorkspace(_:)`` stays, like
    /// `movetoworkspacesilent`)
    case moveWindowToWorkspaceAndFollow(String)
    /// Shows the workspace on the monitor that has the focus, wherever it was
    case summonWorkspace(String)
    case moveWorkspaceToMonitor(MonitorStep, wrapAround: Bool)
    /// Cycles through the layouts: e.g. tiles and accordion, horizontal and vertical, floating and tiling
    case layout([LayoutOption])
    /// Cycles the workspace through its layouts: tiling, scrolling, floating (Omarchy's Super + L)
    case workspaceLayout([WorkspaceLayout])
    /// Toggles the fullscreen
    case fullscreen(FullscreenKind)
    /// Nothing if the window is already fullscreen: e.g. a window rule for a window that is detected again
    case enterFullscreen(FullscreenKind)
    case exitFullscreen(FullscreenKind)
    /// Shows the floating window on every workspace (Hyprland's `pin`)
    case pin(PinState)
    /// Floating, pinned, in the middle of the screen, and back into its tile (Omarchy's "pop window out")
    case popOut(PinState)
    case flattenWorkspaceTree
    /// Makes all floating windows of the workspace tiling
    case tileFloatingWindows
    case balanceSizes
    /// Into the Dock
    case minimizeWindow
    /// The one that was minimized last
    case unminimizeWindow
    case closeWindow
    case closeAllWindowsButCurrent
    case enterMode(String)
    case reloadSettings
    /// Finds windows, workspaces and commands, over all apps. It goes there, or does it
    case search
    case moveMouse(MouseTarget)
    /// Of the Mac
    case volume(VolumeStep)
    /// Any command line, e.g. `exec-and-forget open -a Terminal`
    case custom(String)

    /// How far a window goes at a press, in points, as in the first config of AeroSpace: what Move takes a floating window on by, and what a new
    /// Resize changes a length by, until the user sets another amount
    static let step: UInt = 50

    enum ResizeAmount: Codable, Sendable, Hashable {
        case add(UInt)
        case subtract(UInt)
        case set(UInt)
    }

    enum SizeShare: String, Codable, Sendable, CaseIterable {
        case quarter, third, half, twoThirds, threeQuarters, full

        var share: ResizeCmdArgs.Share {
            let (numerator, denominator): (UInt, UInt) = switch self {
                case .quarter: (1, 4)
                case .third: (1, 3)
                case .half: (1, 2)
                case .twoThirds: (2, 3)
                case .threeQuarters: (3, 4)
                case .full: (1, 1)
            }
            return .init(numerator, denominator).orDie()
        }
    }

    enum PinState: String, Codable, Sendable, CaseIterable {
        case toggle, on, off
    }

    enum Cycle: String, Codable, Sendable, CaseIterable {
        case next, previous
    }

    enum MonitorStep: String, Codable, Sendable, CaseIterable {
        case next, prev
    }

    enum VolumeStep: String, Codable, Sendable, CaseIterable {
        case up, down
        case toggleMute = "mute-toggle"
    }

    enum LayoutOption: String, Codable, Sendable, CaseIterable {
        case tiles, accordion, horizontal, vertical, floating, tiling
    }

    enum FullscreenKind: String, Codable, Sendable, CaseIterable {
        /// The window fills its workspace, the others stay tiled behind it
        case marSpace
        /// The window gets its own macOS Space (the green window button)
        case macOSNative

        fileprivate var command: CmdKind { self == .marSpace ? .fullscreen : .macosNativeFullscreen }
    }

    /// The command and its arguments, as the CLI takes them (not quoted). nil: a custom command line
    private var invocation: (command: CmdKind, arguments: [String])? {
        switch self {
            case .focus(let direction): (.focus, ["--boundaries", FocusCmdArgs.Boundaries.allMonitorsOuterFrame.rawValue, direction.rawValue])
            case .cycleFocus(let step): (.focus, ["--boundaries-action", "wrap-around-the-workspace", step.dfsDirection.rawValue])
            case .focusBackAndForth: (.focusBackAndForth, [])
            case .focusMonitor(let step): (.focusMonitor, ["--wrap-around", step.rawValue])
            case .move(let direction): (.move, ["--boundaries", MoveCmdArgs.Boundaries.allMonitorsOuterFrame.rawValue, direction.rawValue])
            case .swap(let direction): (.swap, [direction.rawValue])
            case .joinWith(let direction): (.joinWith, [direction.rawValue])
            case .resize(let dimension, let amount):
                switch amount {
                    case .add(let value): (.resize, [dimension.rawValue, "+\(value)"])
                    case .subtract(let value): (.resize, [dimension.rawValue, "-\(value)"])
                    case .set(let value): (.resize, [dimension.rawValue, "\(value)"])
                }
            case .resizeThrough(let dimension, let shares): (.resize, [dimension.rawValue] + shares.map(\.share.text))
            case .moveWindowToMonitor(let step, let follows):
                (.moveNodeToMonitor, ["--wrap-around"] + (follows ? ["--focus-follows-window"] : []) + [step.rawValue])
            case .workspace(let name): (.workspace, [name])
            case .toggleWorkspace(let name): (.workspace, ["--auto-back-and-forth", name])
            case .workspaceBackAndForth: (.workspaceBackAndForth, [])
            case .moveWindowToWorkspace(let name): (.moveNodeToWorkspace, [name])
            case .moveWindowToWorkspaceAndFollow(let name): (.moveNodeToWorkspace, ["--focus-follows-window", name])
            case .summonWorkspace(let name): (.summonWorkspace, [name])
            case .moveWorkspaceToMonitor(let step, let wrapAround):
                (.moveWorkspaceToMonitor, (wrapAround ? ["--wrap-around"] : []) + [step.rawValue])
            case .layout(let options): (.layout, options.map(\.rawValue))
            case .workspaceLayout(let layouts): (.workspaceLayout, layouts.map(\.rawValue))
            case .fullscreen(let kind): (kind.command, [])
            case .enterFullscreen(let kind): (kind.command, ["on"])
            case .exitFullscreen(let kind): (kind.command, ["off"])
            case .pin(let state): (.pin, state == .toggle ? [] : [state.rawValue])
            case .popOut(let state): (.popOut, state == .toggle ? [] : [state.rawValue])
            case .flattenWorkspaceTree: (.flattenWorkspaceTree, [])
            case .tileFloatingWindows: (.tileFloatingWindows, [])
            case .balanceSizes: (.balanceSizes, [])
            case .minimizeWindow: (.macosNativeMinimize, [])
            case .unminimizeWindow: (.macosNativeUnminimize, [])
            case .closeWindow: (.close, [])
            case .closeAllWindowsButCurrent: (.closeAllWindowsButCurrent, [])
            case .enterMode(let name): (.mode, [name])
            case .reloadSettings: (.reloadConfig, [])
            case .search: (.search, [])
            case .moveMouse(let target): (.moveMouse, [target.rawValue])
            case .volume(let step): (.volume, [step.rawValue])
            case .custom: nil
        }
    }

    /// What the action tries first: its own command runs only if that fails (`||`)
    private var attemptedFirst: Action? {
        switch self {
            case .move(let direction): .swap(direction)
            default: nil
        }
    }

    /// What a shortcut of the action does while its keys are held, unless the user says otherwise
    var keyRepeat: KeyRepeat {
        switch self {
            case .resize(_, .add), .resize(_, .subtract): .always
            case .move: .ofFloatingWindow
            default: .never
        }
    }

    /// The command line of the action: shown in the window of MarSpace, and where a custom command line starts from
    var commandLine: String {
        if case .custom(let line) = self { return line }
        let line = invocation.map { ([$0.command.rawValue] + $0.arguments).joinArgs() } ?? ""
        return attemptedFirst.map { "\($0.commandLine) || \(line)" } ?? line
    }

    /// The engine command. A typed action builds it from its values, nothing is parsed; its arguments are kept for what the
    /// command prints (e.g. `marspace config`). A custom command line is parsed
    @MainActor var command: ParsedCmd<Shell<any Command>> {
        guard let first = attemptedFirst?.command else { return ownCommand }
        return first.flatMap { first in ownCommand.map { .or([first, $0]) } }
    }

    @MainActor private var ownCommand: ParsedCmd<Shell<any Command>> {
        let rawArgs = invocation?.arguments ?? []
        let args: any CmdArgs
        switch self {
            case .focus(let direction):
                args = FocusCmdArgs(rawArgs: rawArgs.slice, cardinalOrDfsDirection: .direction(direction)).with(\.rawBoundaries, .allMonitorsOuterFrame)
            case .cycleFocus(let step):
                args = FocusCmdArgs(rawArgs: rawArgs.slice, cardinalOrDfsDirection: .dfsNextPrev(step.dfsDirection))
                    .with(\.rawBoundariesAction, .wrapAroundTheWorkspace)
            case .focusBackAndForth: args = FocusBackAndForthCmdArgs(rawArgs: rawArgs.slice)
            case .focusMonitor(let step): args = FocusMonitorCmdArgs(rawArgs: rawArgs.slice, target: .relative(step.nextPrev)).with(\.wrapAround, true)
            case .move(let direction): args = MoveCmdArgs(rawArgs: rawArgs, direction: direction).with(\.rawBoundaries, .allMonitorsOuterFrame)
            case .swap(let direction): args = SwapCmdArgs(rawArgs: rawArgs.slice).with(\.target, .initialized(.direction(direction)))
            case .joinWith(let direction): args = JoinWithCmdArgs(rawArgs: rawArgs, direction: direction)
            case .resize(let dimension, let amount):
                let units: ResizeCmdArgs.Units = switch amount {
                    case .add(let value): .add(value)
                    case .subtract(let value): .subtract(value)
                    case .set(let value): .set(value)
                }
                args = ResizeCmdArgs(rawArgs: rawArgs, dimension: dimension, units: units)
            case .resizeThrough(let dimension, let shares):
                if shares.isEmpty { return .failure("No size is chosen", EXIT_CODE_TWO) }
                args = ResizeCmdArgs(rawArgs: rawArgs, dimension: dimension, units: .shares(shares.map(\.share)))
            case .moveWindowToMonitor(let step, let follows):
                args = MoveNodeToMonitorCmdArgs(rawArgs: rawArgs.slice, target: .relative(step.nextPrev)).with(\.wrapAround, true).with(\.focusFollowsWindow, follows)
            case .workspace(let name), .toggleWorkspace(let name), .moveWindowToWorkspace(let name), .moveWindowToWorkspaceAndFollow(let name), .summonWorkspace(let name):
                // E.g. `next` would be a direction
                let workspace: WorkspaceName
                switch WorkspaceName.parse(name) {
                    case .success(let name): workspace = name
                    case .failure(let message): return .failure(message, EXIT_CODE_TWO)
                }
                let target = WorkspaceTarget.direct(workspace)
                args = switch self {
                    case .summonWorkspace: SummonWorkspaceCmdArgs(rawArgs: rawArgs.slice).with(\.target, .initialized(workspace))
                    case .workspace: WorkspaceCmdArgs(rawArgs: rawArgs.slice).with(\.target, .initialized(target))
                    case .toggleWorkspace:
                        WorkspaceCmdArgs(rawArgs: rawArgs.slice).with(\.target, .initialized(target)).with(\._autoBackAndForth, true)
                    case .moveWindowToWorkspaceAndFollow:
                        MoveNodeToWorkspaceCmdArgs(rawArgs: rawArgs.slice).with(\.target, .initialized(target)).with(\.focusFollowsWindow, true)
                    default: MoveNodeToWorkspaceCmdArgs(rawArgs: rawArgs.slice).with(\.target, .initialized(target))
                }
            case .workspaceBackAndForth: args = WorkspaceBackAndForthCmdArgs(rawArgs: rawArgs.slice)
            case .moveWorkspaceToMonitor(let step, let wrapAround):
                args = MoveWorkspaceToMonitorCmdArgs(rawArgs: rawArgs.slice)
                    .with(\.wrapAround, wrapAround)
                    .with(\.target, .initialized(.relative(step.nextPrev)))
            case .layout(let options):
                if options.isEmpty { return .failure("No layout is chosen", EXIT_CODE_TWO) }
                args = LayoutCmdArgs(rawArgs: rawArgs, toggleBetween: options.map(\.layoutDescription))
            case .workspaceLayout(let layouts):
                if layouts.isEmpty { return .failure("No layout is chosen", EXIT_CODE_TWO) }
                args = WorkspaceLayoutCmdArgs(rawArgs: rawArgs, cycle: layouts)
            case .fullscreen(let kind): args = kind.args(rawArgs, .toggle)
            case .enterFullscreen(let kind): args = kind.args(rawArgs, .on)
            case .exitFullscreen(let kind): args = kind.args(rawArgs, .off)
            case .pin(let state): args = PinCmdArgs(rawArgs: rawArgs, toggle: state == .toggle ? .toggle : state == .on ? .on : .off)
            case .popOut(let state): args = PopOutCmdArgs(rawArgs: rawArgs, toggle: state == .toggle ? .toggle : state == .on ? .on : .off)
            case .flattenWorkspaceTree: args = FlattenWorkspaceTreeCmdArgs(rawArgs: rawArgs.slice)
            case .tileFloatingWindows: args = TileFloatingWindowsCmdArgs(rawArgs: rawArgs.slice)
            case .balanceSizes: args = BalanceSizesCmdArgs(rawArgs: rawArgs.slice)
            case .minimizeWindow: args = MacosNativeMinimizeCmdArgs(rawArgs: rawArgs.slice)
            case .unminimizeWindow: args = MacosNativeUnminimizeCmdArgs(rawArgs: rawArgs.slice)
            case .closeWindow: args = CloseCmdArgs(rawArgs: rawArgs.slice)
            case .closeAllWindowsButCurrent: args = CloseAllWindowsButCurrentCmdArgs(rawArgs: rawArgs.slice)
            case .enterMode(let name): args = ModeCmdArgs(rawArgs: rawArgs.slice).with(\.targetMode, .initialized(name))
            case .reloadSettings: args = ReloadConfigCmdArgs(rawArgs: rawArgs.slice)
            case .search: args = SearchCmdArgs(rawArgs: rawArgs.slice)
            case .moveMouse(let target): args = MoveMouseCmdArgs(rawArgs: rawArgs, mouseTarget: target)
            case .volume(let step): args = VolumeCmdArgs(rawArgs: rawArgs.slice).with(\.action, .initialized(step.volumeAction))
            case .custom(let line): return parseCommand(line, allowExecAndForget: true, allowEval: false)
        }
        return args.toCommand().map { .cmd($0) }
    }
}

extension Action.Cycle {
    fileprivate var dfsDirection: DfsNextPrev { self == .next ? .dfsNext : .dfsPrev }
}

extension Action.MonitorStep {
    fileprivate var nextPrev: NextPrev { self == .next ? .next : .prev }
}

extension Action.VolumeStep {
    fileprivate var volumeAction: VolumeAction {
        switch self {
            case .up: .up
            case .down: .down
            case .toggleMute: .muteToggle
        }
    }
}

extension Action.LayoutOption {
    fileprivate var layoutDescription: LayoutCmdArgs.LayoutDescription {
        switch self {
            case .tiles: .tiles
            case .accordion: .accordion
            case .horizontal: .horizontal
            case .vertical: .vertical
            case .floating: .floating
            case .tiling: .tiling
        }
    }
}

extension Action.FullscreenKind {
    fileprivate func args(_ rawArgs: [String], _ toggle: ToggleEnum) -> any CmdArgs {
        switch self {
            case .marSpace: FullscreenCmdArgs(rawArgs: rawArgs, toggle: toggle)
            case .macOSNative: MacosNativeFullscreenCmdArgs(rawArgs: rawArgs.slice).with(\.toggle, toggle)
        }
    }
}
