public struct SubscribeCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    fileprivate init(rawArgs: StrArrSlice) {
        self.commonState = .init(rawArgs)
    }
    public static let parser: CmdParser<Self> = .init(
        kind: .subscribe,
        help: subscribe_help_generated,
        arguments: [
            .optionalPosition(\.events, .value(.events, .list(of: .word(ServerEventType.self), distinct: true)) { Set($0) }),
            .flag(.all, \.allAlias),
            .flag(.noSendInitial, \.sendInitial, sets: false),
        ],
        rules: [
            .atLeastOne([.all, .events]),
            .atMostOne([.all, .events]),
        ],
    )

    fileprivate var allAlias: Bool = false
    public var sendInitial = true
    public var events: Set<ServerEventType> = []
}

public func parseSubscribeCmdArgs(_ args: StrArrSlice) -> ParsedCmd<SubscribeCmdArgs> {
    parseSpecificCmdArgs(SubscribeCmdArgs(rawArgs: args), args)
        .map { raw in
            raw.allAlias ? raw.with(\.events, Set(ServerEventType.allCases)).with(\.allAlias, false) : raw
        }
}

public enum ServerEventType: String, Codable, CaseIterable, Sendable {
    case focusChanged = "focus-changed"
    case focusedMonitorChanged = "focused-monitor-changed"
    case workspaceChanged = "focused-workspace-changed"
    case modeChanged = "mode-changed"
    case windowDetected = "window-detected"
    case bindingTriggered = "binding-triggered"
}
