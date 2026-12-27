/// What kind of thing a command does, for agents
public enum AgentUse: Equatable, Sendable {
    /// Changes nothing
    case look
    /// Moves, resizes and focuses. Nothing is lost by it
    case arrange
    case close
    /// Runs what the user set up, or shows it: custom command lines are in it
    case shortcuts
    /// Not a tool, but the way of the subscriptions
    case listen
    /// - Parameter reason: goes on after "Agents can't use it: "
    case never(_ reason: String)
}

extension CmdKind {
    /// Without a default: a new command doesn't compile until somebody decided
    public var agentUse: AgentUse {
        switch self {
            case .listApps, .listMonitors, .listWindows, .listWorkspaces: .look
            case .balanceSizes, .flattenWorkspaceTree, .focus, .focusBackAndForth, .focusMonitor, .fullscreen, .joinWith, .layout, .macosNativeFullscreen,
                 .macosNativeMinimize, .macosNativeUnminimize, .move, .moveMouse, .moveNodeToMonitor, .moveNodeToWorkspace, .moveWorkspaceToMonitor, .pin,
                 .popOut, .resize, .summonWorkspace, .swap, .tileFloatingWindows, .volume, .workspace, .workspaceBackAndForth, .workspaceLayout: .arrange
            case .close: .close
            case .config, .listModes, .mode, .runCallback, .triggerBinding: .shortcuts
            case .subscribe: .listen
            case .closeAllWindowsButCurrent: .never("it closes windows without naming them")
            case .debugWindows: .never("it records windows")
            case .enable: .never("it turns \(aeroSpaceAppName) off, with its shortcuts")
            case .eval: .never("it runs other commands")
            case .execAndForget: .never("it runs any program")
            case .listExecEnvVars: .never("the variables can have secrets")
            case .mcp: .never("it's what they use already")
            case .reloadConfig: .never("the settings apply at once")
            case .search: .never("it takes the keyboard")
            case .split: .never("the normalization of the tiles takes it back")
            case ._false, ._true, .echo, .test, .testNot: .never("it's a part of scripts")
        }
    }
}

/// What the user lets agents do. Off until they decide otherwise
public enum AgentAccess: Codable, CaseIterable, Equatable, Sendable {
    case off
    case look

    public func allows(_ use: AgentUse) -> Bool {
        switch self {
            case .off: false
            case .look: use == .look
        }
    }

    /// Whether there is a level that allows it: those are the tools, whatever the user chose. A refusal says where to choose
    public static func canAllow(_ use: AgentUse) -> Bool { allCases.contains { $0.allows(use) } }
}
