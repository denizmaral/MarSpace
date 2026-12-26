public struct ListWorkspacesCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public static let parser: CmdParser<Self> = .init(
        kind: .listWorkspaces,
        help: list_workspaces_help_generated,
        arguments: [
            .flag(.all, \.all),
            .flag(.focused, \.focused),
            .option(.monitor, \.filteringFlags.onMonitors, .list(of: .monitorId)),
            .flagOrNo(.visible, \.filteringFlags.visible),
            .flagOrNo(.empty, \.filteringFlags.empty),
            .format(\._format, for: .workspace),
            .flag(.count, \.outputOnlyCount),
            .flag(.json, \.json),
        ],
        rules: [
            .atLeastOne([.all, .focused, .monitor]),
            .alone(.all, except: .ofTheOutput),
            .alone(.focused, except: .ofTheOutput),
            .atMostOne([.count, .format]),
            .atMostOne([.count, .json]),
        ],
    )

    fileprivate var all: Bool = false // Alias
    fileprivate var focused: Bool = false // Alias

    public var filteringFlags = FilteringFlags()
    public var _format: [InterToken<InterVar>] = [.interVar(.formatVar(.workspace(.workspaceName)))]
    public var outputOnlyCount: Bool = false
    public var json: Bool = false

    public struct FilteringFlags: Withable, Equatable, Sendable {
        public var onMonitors: [MonitorId] = []
        public var visible: Bool?
        public var empty: Bool?
    }
}

extension ListWorkspacesCmdArgs {
    public var format: [InterToken<InterVar>] { _format.isEmpty ? [.interVar(.formatVar(.workspace(.workspaceName)))] : _format }
}

extension SubCommandParser<ListWorkspacesCmdArgs> {
    static var listWorkspaces: Self {
        .init({ .init(commonState: .init($0)) }) { raw in
            if raw.json, let msg = getErrorIfFormatIsIncompatibleWithJson(raw._format) { return .failure([msg]) }
            // Expand the aliases. Only one of them is given
            if raw.all { return .cmd(raw.with(\.filteringFlags.onMonitors, [.all]).with(\.all, false)) }
            if raw.focused { return .cmd(raw.with(\.filteringFlags.onMonitors, [.focused]).with(\.filteringFlags.visible, true).with(\.focused, false)) }
            return .cmd(raw)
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
