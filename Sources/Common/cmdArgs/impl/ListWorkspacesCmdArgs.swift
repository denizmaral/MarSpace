public struct ListWorkspacesCmdArgs: ListCmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public static let objects = AeroObjKind.workspace
    public static let defaultFormat: [InterToken<InterVar>] = [.interVar(.formatVar(.workspace(.workspaceName)))]
    public static let parser: CmdParser<Self> = .init(
        kind: .listWorkspaces,
        help: list_workspaces_help_generated,
        arguments: [
            .flag(.all, \.all, role: .alias),
            .flag(.focused, \.focused),
            .option(.monitor, \.filteringFlags.onMonitors, .list(of: .monitorId)),
            .flagOrNo(.visible, \.filteringFlags.visible),
            .flagOrNo(.empty, \.filteringFlags.empty),
        ] + Argument.output,
        rules: [
            .atLeastOne([.all, .focused, .monitor], agentsMean: .allMonitors),
            .alone(.all, except: .ofTheOutput),
            .alone(.focused, except: .ofTheOutput),
        ] + .ofTheOutput,
    )

    fileprivate var all: Bool = false // Alias
    fileprivate var focused: Bool = false // Alias

    public var filteringFlags = FilteringFlags()
    public var _format = Self.defaultFormat
    public var outputOnlyCount: Bool = false
    public var json: Bool = false

    public struct FilteringFlags: Withable, Equatable, Sendable {
        public var onMonitors: [MonitorId] = []
        public var visible: Bool?
        public var empty: Bool?
    }
}

extension SubCommandParser<ListWorkspacesCmdArgs> {
    static var listWorkspaces: Self {
        .init(list: { .init(commonState: .init($0)) }) { raw in // Only one of the aliases is given
            if raw.all { return raw.with(\.filteringFlags.onMonitors, [.all]).with(\.all, false) }
            if raw.focused { return raw.with(\.filteringFlags.onMonitors, [.focused]).with(\.filteringFlags.visible, true).with(\.focused, false) }
            return raw
        }
    }
}

public enum MonitorId: Equatable, Sendable {
    case focused
    case all
    case mouse
    case index(Int)
}

extension ArgValue<MonitorId> {
    static var monitorId: Self {
        .oneOf(["focused": .focused, "mouse": .mouse, "all": .all], orElse: ArgValue<Int>.integer("<monitor-id>").map { .index($0 - 1) })
    }
}

extension ArgRule.Given {
    static let allMonitors = Self(name: .monitor, words: ["all"])
}
