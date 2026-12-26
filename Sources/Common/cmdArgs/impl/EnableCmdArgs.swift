public struct EnableCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .enable,
        help: enable_help_generated,
        arguments: [
            .position(\.targetState, .value(.state, .word(State.self))),
            .flag(.failIfNoop, \.failIfNoop),
        ],
        rules: [
            .needs(.failIfNoop, .state, in: [State.on, .off]),
        ],
    )
    public var targetState: Lateinit<State> = .uninitialized
    public var failIfNoop: Bool = false

    public init(rawArgs: [String], targetState: State) {
        self.commonState = .init(rawArgs.slice)
        self.targetState = .initialized(targetState)
    }

    public enum State: String, CaseIterable, Sendable {
        case on, off, toggle
    }
}
