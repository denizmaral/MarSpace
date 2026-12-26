public struct MoveNodeToWorkspaceCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public static let parser: CmdParser<Self> = .init(
        kind: .moveNodeToWorkspace,
        help: move_node_to_workspace_help_generated,
        arguments: [
            .position(\.target, .step, .name),
            .windowId,
            .flag(.wrapAround, \._wrapAround),
            .flag(.focusFollowsWindow, \.focusFollowsWindow),
            .flag(.failIfNoop, \.failIfNoop),
            .stdin,
            .noStdin,
        ],
        rules: [
            .needs(.wrapAround, .step),
            .atMostOne([.step, .failIfNoop]),
            .atMostOne([.step, .windowId]),
            .needs(.stdin, .step),
            .needs(.noStdin, .step),
            .atMostOne([.stdin, .noStdin]),
        ],
    )

    public var _wrapAround: Bool?
    public var failIfNoop: Bool = false
    public var focusFollowsWindow: Bool = false
    public var target: Lateinit<WorkspaceTarget> = .uninitialized

    public init(rawArgs: StrArrSlice) {
        self.commonState = .init(rawArgs)
    }
}

extension MoveNodeToWorkspaceCmdArgs {
    public var wrapAround: Bool { _wrapAround ?? false }
    public var useStdin: Bool { commonState.explicitStdinFlag ?? false }
}
