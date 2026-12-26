public struct MoveNodeToMonitorCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .moveNodeToMonitor,
        help: move_node_to_monitor_help_generated,
        arguments: [
            .position(\.target, .direction, .step, .patterns),
            .windowId,
            .flag(.wrapAround, \.wrapAround),
            .flag(.focusFollowsWindow, \.focusFollowsWindow),
            .flag(.failIfNoop, \.failIfNoop),
        ],
        rules: [
            .atMostOne([.wrapAround, .monitorPatterns]),
            .needs(.failIfNoop, .monitorPatterns),
        ],
    )

    public init(rawArgs: StrArrSlice = [], target: MonitorTarget) {
        self.commonState = .init(rawArgs)
        self.target = .initialized(target)
    }

    public var failIfNoop: Bool = false
    public var focusFollowsWindow: Bool = false
    public var wrapAround: Bool = false
    public var target: Lateinit<MonitorTarget> = .uninitialized
}
