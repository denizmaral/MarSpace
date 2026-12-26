public struct JoinWithCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }

    public init(rawArgs: [String], direction: CardinalDirection) {
        self.commonState = .init(rawArgs.slice)
        self.direction = .initialized(direction)
    }

    public static let parser: CmdParser<Self> = .init(
        kind: .joinWith,
        help: join_with_help_generated,
        arguments: [
            .position(\.direction, .value(.direction, .word(CardinalDirection.self))),
            .windowId,
        ],
    )

    public var direction: Lateinit<CardinalDirection> = .uninitialized
}
