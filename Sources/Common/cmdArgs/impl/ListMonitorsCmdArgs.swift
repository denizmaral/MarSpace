public struct ListMonitorsCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .listMonitors,
        help: list_monitors_help_generated,
        arguments: [
            .flagOrNo(.focused, \.focused),
            .flagOrNo(.mouse, \.mouse),
            .format(\._format, for: .monitor),
            .flag(.count, \.outputOnlyCount),
            .flag(.json, \.json),
        ],
        rules: [
            .atMostOne([.count, .format]),
            .atMostOne([.count, .json]),
        ],
    )

    public var focused: Bool?
    public var mouse: Bool?
    public var _format: [InterToken<InterVar>] = []
    public var outputOnlyCount: Bool = false
    public var json: Bool = false
}

extension ListMonitorsCmdArgs {
    public var format: [InterToken<InterVar>] {
        _format.isEmpty
            ? [
                .interVar(.formatVar(.monitor(.monitorId_oneBased))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
                .interVar(.formatVar(.monitor(.monitorName))),
            ]
            : _format
    }
}

func parseListMonitorsCmdArgs(_ args: StrArrSlice) -> ParsedCmd<ListMonitorsCmdArgs> {
    parseSpecificCmdArgs(ListMonitorsCmdArgs(rawArgs: args), args)
        .flatMap { if $0.json, let msg = getErrorIfFormatIsIncompatibleWithJson($0._format) { .failure([msg]) } else { .cmd($0) } }
}
