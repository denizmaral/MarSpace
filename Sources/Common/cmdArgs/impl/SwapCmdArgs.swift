public struct SwapCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .swap,
        help: swap_help_generated,
        arguments: [
            .position(
                \.target,
                .value(.direction, .word(CardinalDirection.self)) { .direction($0) },
                .value(.dfsStep, .word(DfsNextPrev.self)) { .dfsNextPrev($0) },
            ),
            .windowId,
            .flag(.swapFocus, \.swapFocus),
            .flag(.wrapAround, \.wrapAround),
        ],
    )

    public var target: Lateinit<CardinalOrDfsDirection> = .uninitialized
    public var swapFocus: Bool = false
    public var wrapAround: Bool = false
}
