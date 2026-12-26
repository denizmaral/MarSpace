public struct ListWindowsCmdArgs: ListCmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public static let objects = AeroObjKind.window
    public static let defaultFormat: [InterToken<InterVar>] = [
        .interVar(.formatVar(.window(.windowId))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
        .interVar(.formatVar(.app(.appName))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
        .interVar(.formatVar(.window(.windowTitle))),
    ]
    public static let parser: CmdParser<Self> = .init(
        kind: .listWindows,
        help: list_windows_help_generated,
        arguments: [
            .flag(.all, \.allAlias, role: .alias),
            .flag(.focused, \.filteringFlags.focused),
            .option(.monitor, \.filteringFlags.monitors, .list(of: .monitorId)),
            .option(.workspace, \.filteringFlags.workspaces, .list(of: .workspaceFilter)),
            .option(.pid, \.filteringFlags.pidFilter, .integer("<pid>")),
            .option(.appBundleId, \.filteringFlags.appIdFilter, .text("<app-bundle-id>"), otherSpelling: "--app-id"),
        ] + Argument.output,
        rules: [
            .atLeastOne([.all, .focused, .monitor, .workspace], agentsMean: .allMonitors),
            .alone(.all, except: .ofTheOutput, hint: "'--monitor all' lists the same windows and goes with other filters"),
            .alone(.focused, except: .ofTheOutput),
        ] + .ofTheOutput,
    )

    fileprivate var allAlias: Bool = false

    public var filteringFlags = FilteringFlags()
    public var _format: [InterToken<InterVar>] = []
    public var outputOnlyCount: Bool = false
    public var json: Bool = false

    public struct FilteringFlags: Withable, Equatable, Sendable {
        public var monitors: [MonitorId] = []
        public var focused: Bool = false
        public var workspaces: [WorkspaceFilter] = []
        public var pidFilter: Int32?
        public var appIdFilter: String?
    }
}

extension SubCommandParser<ListWindowsCmdArgs> {
    static var listWindows: Self {
        .init(list: { .init(commonState: .init($0)) }) { $0.allAlias ? $0.with(\.filteringFlags.monitors, [.all]).with(\.allAlias, false) : $0 }
    }
}

public enum WorkspaceFilter: Equatable, Sendable {
    case focused
    case visible
    case name(WorkspaceName)
}

extension ArgValue<WorkspaceFilter> {
    fileprivate static var workspaceFilter: Self {
        .oneOf(["focused": .focused, "visible": .visible], orElse: ArgValue<WorkspaceName>.workspaceName.map { .name($0) })
    }
}
