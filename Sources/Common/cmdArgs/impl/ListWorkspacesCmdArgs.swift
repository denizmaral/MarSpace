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
            .excludes(.all, [.focused, .monitor, .visible, .empty]),
            .excludes(.focused, [.monitor, .visible, .empty]),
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

func parseListWorkspacesCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ListWorkspacesCmdArgs> {
    parseSpecificCmdArgs(ListWorkspacesCmdArgs(commonState: .init(args)), args)
        .map { raw in
            raw.all ? raw.with(\.filteringFlags.onMonitors, [.all]).with(\.all, false) : raw
        }
        .map { raw in // Expand alias
            raw.focused
                ? raw.with(\.filteringFlags.onMonitors, [.focused])
                    .with(\.filteringFlags.visible, true)
                    .with(\.focused, false)
                : raw
        }
        .flatMap { if $0.json, let msg = getErrorIfFormatIsIncompatibleWithJson($0._format) { .failure([msg]) } else { .cmd($0) } }
}

public enum MonitorId: Equatable, Sendable {
    case focused
    case all
    case mouse
    case index(Int)
}

extension ArgValue<MonitorId> {
    static var monitorId: Self {
        .init(forms: ["<monitor-id>", "focused", "mouse", "all"]) { words in
            switch words[0] {
                case "focused": .succ(.focused, advanceBy: 1)
                case "mouse": .succ(.mouse, advanceBy: 1)
                case "all": .succ(.all, advanceBy: 1)
                default: ArgValue<Int>.integer("<monitor-id>").map { .index($0 - 1) }.read(words)
            }
        }
    }
}
