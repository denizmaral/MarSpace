public struct MoveWorkspaceToMonitorCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .moveWorkspaceToMonitor,
        help: move_workspace_to_monitor_help_generated,
        arguments: [
            .position(\.target, .direction, .step, .patterns),
            .workspace,
            .flag(.wrapAround, \.wrapAround),
        ],
        rules: [
            .patternsDontWrapAround,
        ],
    )

    public var wrapAround: Bool = false
    public var target: Lateinit<MonitorTarget> = .uninitialized
}
