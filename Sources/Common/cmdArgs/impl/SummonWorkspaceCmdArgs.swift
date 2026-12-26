public struct SummonWorkspaceCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .summonWorkspace,
        help: summon_workspace_help_generated,
        arguments: [
            .position(\.target, .value(.workspaceName, .workspaceName, dashes: .optional)),
            .flag(.failIfNoop, \.failIfNoop),
        ],
    )

    public var target: Lateinit<WorkspaceName> = .uninitialized
    public var failIfNoop: Bool = false
}
