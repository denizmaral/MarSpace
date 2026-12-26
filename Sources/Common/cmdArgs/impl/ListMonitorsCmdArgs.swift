public struct ListMonitorsCmdArgs: ListCmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let objects = AeroObjKind.monitor
    public static let defaultFormat: [InterToken<InterVar>] = [
        .interVar(.formatVar(.monitor(.monitorId_oneBased))), .interVar(.plainInterVar(.rightPadding)), .literal(" | "),
        .interVar(.formatVar(.monitor(.monitorName))),
    ]
    public static let parser: CmdParser<Self> = .init(
        kind: .listMonitors,
        help: list_monitors_help_generated,
        arguments: [
            .flagOrNo(.focused, \.focused),
            .flagOrNo(.mouse, \.mouse),
        ] + Argument.output,
        rules: .ofTheOutput,
    )

    public var focused: Bool?
    public var mouse: Bool?
    public var _format: [InterToken<InterVar>] = []
    public var outputOnlyCount: Bool = false
    public var json: Bool = false
}
