public struct EchoCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .echo,
        help: echo_help_generated,
        arguments: [
            .flag(.stderr, \.isStderr),
            .windowId,
            .position(\.args, .value(.text, .rest(of: .interpolatedText("<string>")), dashes: .required)),
        ],
    )

    public var args: Lateinit<[[InterToken<InterVar>]]> = .uninitialized
    public var isStderr: Bool = false
}
