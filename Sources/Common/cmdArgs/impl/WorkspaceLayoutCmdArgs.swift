public struct WorkspaceLayoutCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .workspaceLayout,
        help: workspace_layout_help_generated,
        arguments: [
            .position(\.cycle, .value(.layouts, .list(of: .word(WorkspaceLayout.self)))),
            .workspace,
            .flag(.failIfNoop, \.failIfNoop),
        ],
        rules: [
            .single(.failIfNoop, .layouts),
        ],
    )

    /// The layouts to cycle through: the workspace takes the one after its layout, the first one if its layout isn't
    /// among them
    public var cycle: Lateinit<[WorkspaceLayout]> = .uninitialized
    public var failIfNoop: Bool = false

    public init(rawArgs: [String], cycle: [WorkspaceLayout]) {
        self.commonState = .init(rawArgs.slice)
        self.cycle = .initialized(cycle)
    }
}
