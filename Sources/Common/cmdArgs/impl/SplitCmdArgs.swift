public struct SplitCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .split,
        help: split_help_generated,
        arguments: [
            .position(\.arg, .value(.direction, .word(SplitArg.self))),
            .windowId,
        ],
    )

    public var arg: Lateinit<SplitArg> = .uninitialized

    public enum SplitArg: String, CaseIterable, Sendable {
        case horizontal, vertical, opposite
    }
}
