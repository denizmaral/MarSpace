public struct ModeCmdArgs: CmdArgs {
    /*conforms*/ public var commonState: CmdArgsCommonState
    public init(rawArgs: StrArrSlice) { self.commonState = .init(rawArgs) }
    public static let parser: CmdParser<Self> = .init(
        kind: .mode,
        help: mode_help_generated,
        arguments: [
            .position(\.targetMode, .value(.targetMode, .text("<binding-mode>"), dashes: .optional)),
        ],
    )

    public var targetMode: Lateinit<String> = .uninitialized
}
