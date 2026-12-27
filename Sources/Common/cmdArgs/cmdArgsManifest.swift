public enum CmdKind: String, CaseIterable, Equatable, Sendable {
    // Sorted

    case balanceSizes = "balance-sizes"
    case close
    case closeAllWindowsButCurrent = "close-all-windows-but-current"
    case config
    case debugWindows = "debug-windows"
    case echo
    case enable
    case eval
    case execAndForget = "exec-and-forget"

    case _false = "false"

    case flattenWorkspaceTree = "flatten-workspace-tree"
    case focus
    case focusBackAndForth = "focus-back-and-forth"
    case focusMonitor = "focus-monitor"
    case fullscreen
    case joinWith = "join-with"
    case layout
    case listApps = "list-apps"
    case listExecEnvVars = "list-exec-env-vars"
    case listModes = "list-modes"
    case listMonitors = "list-monitors"
    case listWindows = "list-windows"
    case listWorkspaces = "list-workspaces"
    case macosNativeFullscreen = "macos-native-fullscreen"
    case macosNativeMinimize = "macos-native-minimize"
    case macosNativeUnminimize = "macos-native-unminimize"
    case mcp
    case mode
    case move = "move"
    case moveMouse = "move-mouse"
    case moveNodeToMonitor = "move-node-to-monitor"
    case moveNodeToWorkspace = "move-node-to-workspace"
    case moveWorkspaceToMonitor = "move-workspace-to-monitor"
    case pin
    case popOut = "pop-out"
    case reloadConfig = "reload-config"
    case resize
    case runCallback = "run-callback"
    case search
    case split
    case subscribe
    case summonWorkspace = "summon-workspace"
    case swap
    case tileFloatingWindows = "tile-floating-windows"
    case test
    case testNot = "test-not"
    case triggerBinding = "trigger-binding"

    case _true = "true"

    case volume
    case workspace
    case workspaceBackAndForth = "workspace-back-and-forth"
    case workspaceLayout = "workspace-layout"
}

func initSubcommands() -> [String: any SubCommandParserProtocol] {
    var result: [String: any SubCommandParserProtocol] = [:]
    for kind in CmdKind.allCases {
        switch kind {
            case .balanceSizes:
                result[kind.rawValue] = SubCommandParser(BalanceSizesCmdArgs.init)
            case .close:
                result[kind.rawValue] = SubCommandParser(CloseCmdArgs.init)
            case .closeAllWindowsButCurrent:
                result[kind.rawValue] = SubCommandParser(CloseAllWindowsButCurrentCmdArgs.init)
            case .config:
                result[kind.rawValue] = SubCommandParser(ConfigCmdArgs.init)
            case .debugWindows:
                result[kind.rawValue] = SubCommandParser(DebugWindowsCmdArgs.init)
            case .echo:
                result[kind.rawValue] = SubCommandParser(EchoCmdArgs.init)
            case .enable:
                result[kind.rawValue] = SubCommandParser(EnableCmdArgs.init)
            case .eval:
                result[kind.rawValue] = SubCommandParser(EvalCmdArgs.init)
            case .execAndForget:
                break // exec-and-forget is parsed separately
            case ._false:
                result[kind.rawValue] = SubCommandParser(FalseCmdArgs.init)
            case .flattenWorkspaceTree:
                result[kind.rawValue] = SubCommandParser(FlattenWorkspaceTreeCmdArgs.init)
            case .focus:
                result[kind.rawValue] = SubCommandParser(FocusCmdArgs.init)
            case .focusBackAndForth:
                result[kind.rawValue] = SubCommandParser(FocusBackAndForthCmdArgs.init)
            case .focusMonitor:
                result[kind.rawValue] = SubCommandParser(FocusMonitorCmdArgs.init)
            case .fullscreen:
                result[kind.rawValue] = SubCommandParser(FullscreenCmdArgs.init)
            case .joinWith:
                result[kind.rawValue] = SubCommandParser(JoinWithCmdArgs.init)
            case .layout:
                result[kind.rawValue] = SubCommandParser(LayoutCmdArgs.init)
            case .listApps:
                result[kind.rawValue] = SubCommandParser(list: ListAppsCmdArgs.init)
            case .listExecEnvVars:
                result[kind.rawValue] = SubCommandParser(ListExecEnvVarsCmdArgs.init)
            case .listModes:
                result[kind.rawValue] = SubCommandParser(ListModesCmdArgs.init)
            case .listMonitors:
                result[kind.rawValue] = SubCommandParser(list: ListMonitorsCmdArgs.init)
            case .listWindows:
                result[kind.rawValue] = SubCommandParser.listWindows
            case .listWorkspaces:
                result[kind.rawValue] = SubCommandParser.listWorkspaces
            case .macosNativeFullscreen:
                result[kind.rawValue] = SubCommandParser(MacosNativeFullscreenCmdArgs.init)
            case .macosNativeMinimize:
                result[kind.rawValue] = SubCommandParser(MacosNativeMinimizeCmdArgs.init)
            case .macosNativeUnminimize:
                result[kind.rawValue] = SubCommandParser(MacosNativeUnminimizeCmdArgs.init)
            case .mcp:
                result[kind.rawValue] = SubCommandParser(McpCmdArgs.init)
            case .mode:
                result[kind.rawValue] = SubCommandParser(ModeCmdArgs.init)
            case .pin:
                result[kind.rawValue] = SubCommandParser(PinCmdArgs.init)
            case .popOut:
                result[kind.rawValue] = SubCommandParser(PopOutCmdArgs.init)
            case .move:
                result[kind.rawValue] = SubCommandParser(MoveCmdArgs.init)
                // deprecated
                result["move-through"] = SubCommandParser(MoveCmdArgs.init)
            case .moveMouse:
                result[kind.rawValue] = SubCommandParser(MoveMouseCmdArgs.init)
            case .moveNodeToMonitor:
                result[kind.rawValue] = SubCommandParser(MoveNodeToMonitorCmdArgs.init)
            case .moveNodeToWorkspace:
                result[kind.rawValue] = SubCommandParser(MoveNodeToWorkspaceCmdArgs.init)
            case .moveWorkspaceToMonitor:
                result[kind.rawValue] = SubCommandParser(MoveWorkspaceToMonitorCmdArgs.init)
                // deprecated. It takes --wrap-around with a monitor pattern too, as ever
                result["move-workspace-to-display"] = SubCommandParser(MoveWorkspaceToMonitorCmdArgs.init, without: .patternsDontWrapAround)
            case .reloadConfig:
                result[kind.rawValue] = SubCommandParser(ReloadConfigCmdArgs.init)
            case .resize:
                result[kind.rawValue] = SubCommandParser(ResizeCmdArgs.init)
            case .search:
                result[kind.rawValue] = SubCommandParser(SearchCmdArgs.init)
            case .runCallback:
                result[kind.rawValue] = SubCommandParser(RunCallbackCmdArgs.init)
            case .split:
                result[kind.rawValue] = SubCommandParser(SplitCmdArgs.init)
            case .subscribe:
                result[kind.rawValue] = SubCommandParser.subscribe
            case .summonWorkspace:
                result[kind.rawValue] = SubCommandParser(SummonWorkspaceCmdArgs.init)
            case .swap:
                result[kind.rawValue] = SubCommandParser(SwapCmdArgs.init)
            case .tileFloatingWindows:
                result[kind.rawValue] = SubCommandParser(TileFloatingWindowsCmdArgs.init)
            case .test:
                result[kind.rawValue] = SubCommandParser(TestCmdArgs.init)
            case .testNot:
                result[kind.rawValue] = SubCommandParser(TestNotCmdArgs.init)
            case .triggerBinding:
                result[kind.rawValue] = SubCommandParser(TriggerBindingCmdArgs.init)
            case ._true:
                result[kind.rawValue] = SubCommandParser(TrueCmdArgs.init)
            case .volume:
                result[kind.rawValue] = SubCommandParser(VolumeCmdArgs.init)
            case .workspace:
                result[kind.rawValue] = SubCommandParser(WorkspaceCmdArgs.init)
            case .workspaceBackAndForth:
                result[kind.rawValue] = SubCommandParser(WorkspaceBackAndForthCmdArgs.init)
            case .workspaceLayout:
                result[kind.rawValue] = SubCommandParser(WorkspaceLayoutCmdArgs.init)
        }
    }
    return result
}
